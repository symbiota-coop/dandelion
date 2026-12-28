# Whether an organisation may have Dandelion email people in its own words: its mailer, and its own subjects, text and
# links in ticket, reminder and feedback emails. Anyone can make an organisation and type in anyone's address, so until
# someone has checked who's behind it, its attendees get Dandelion's standard emails and its mailer is off. Everything
# else works without it, as do emails through its own Mailgun account
#
# A payment provider that has verified the account connected to it approves it (Stripe or GoCardless, looked up when it's
# connected, when the organisation asks and nightly), or else a site admin does. The other providers can't: PayPal's API
# doesn't say, and anyone can type in a collective's name or a crypto address
module OrganisationEmailApproval
  extend ActiveSupport::Concern

  included do
    field :emails_approved_at, type: Time
    # The provider's account that approved it, e.g. stripe:acct_123
    field :emails_approval_account, type: String
    field :emails_approval_requested_at, type: Time
    # By a site admin. Nothing but a site admin approves it again
    field :emails_blocked, type: Mongoid::Boolean
    # The providers' accounts it was blocked with, so that disconnecting them from it doesn't free them to approve another
    # (one blocked before this field was added has just its emails_approval_account)
    field :emails_blocked_accounts, type: Array

    after_save :check_email_approval_later, if: -> { gocardless_access_token && previous_changes.key?('gocardless_access_token') && !emails_approved? }
  end

  class_methods do
    # Those approved by or blocked with any of these providers' accounts, or connected to them. An organisation's GoCardless
    # account is known only by asking GoCardless, so those connected to one are found by its access token
    def with_payment_accounts(accounts, gocardless_access_token)
      conditions = [{ :emails_approval_account.in => accounts }, { :emails_blocked_accounts.in => accounts }]
      accounts.grep(/\Astripe:/) { |account| conditions << { stripe_connect_json: /"#{Regexp.escape(account.delete_prefix('stripe:'))}"/ } }
      conditions << { gocardless_access_token: gocardless_access_token } if gocardless_access_token
      self.and('$or' => conditions)
    end

    # Those a provider might approve by now, having finished verifying them since they connected it
    def approve_emails_of_verified
      self.and(:emails_approved_at => nil, :emails_blocked.ne => true, '$or' => [{ :stripe_connect_json.ne => nil }, { :gocardless_access_token.ne => nil }]).each(&:check_email_approval!)
    end
  end

  def emails_approved?
    emails_approved_at.present? && !emails_blocked?
  end

  # Approves it if a provider has verified its account, unless a site admin blocked it, or another organisation with the
  # same account. Returns whether it's approved
  def check_email_approval!
    return emails_approved? if emails_blocked? || emails_approved_at

    account = verified_payment_account
    return false if account.nil? || Organisation.and(emails_blocked: true).with_payment_accounts([account], gocardless_access_token).exists?

    set(emails_approved_at: Time.now, emails_approval_account: account)
    true
  end

  def check_email_approval_later
    delay.check_email_approval!
  end

  # Returns whether it's approved. If not, asks the site admins, at most once a day
  def request_email_approval!(account)
    return true if check_email_approval!

    unless emails_approval_requested_at && emails_approval_requested_at > 1.day.ago
      set(emails_approval_requested_at: Time.now)
      Mailer.deliver(
        to: Account.and(admin: true),
        subject: "[Email approval] #{name}",
        text: "#{account.name} (#{ENV['BASE_URI']}/u/#{account.username}) asked for #{name} (#{url}) to be able to email people in its own words" \
              "#{', which a site admin has blocked' if emails_blocked?}.\n\nApprove or block it: #{url}/edit#tab-emails"
      )
    end
    false
  end

  def approve_emails!
    set(emails_approved_at: Time.now, emails_blocked: false, emails_blocked_accounts: nil)
    Mailer.deliver(:emails_approved, to: admins, subject: -> { I18n.t('models.organisation_email_approval.approved_subject', name: name) }, locals: { organisation: self })
  end

  # Blocks the others with the same payment accounts too, as whoever's behind one is behind them all. Its GoCardless account
  # counts whether or not GoCardless has verified it, as it may do later
  def block_emails!
    accounts = [*emails_blocked_accounts, emails_approval_account, ("stripe:#{stripe_user_id}" if stripe_user_id), gocardless_account(gocardless_creditor)].compact.uniq
    [self, *Organisation.and(:id.ne => id).with_payment_accounts(accounts, gocardless_access_token)].each do |organisation|
      organisation.set(emails_blocked: true, emails_approved_at: nil, emails_blocked_accounts: organisation.emails_blocked_accounts.to_a | accounts)
    end
  end

  private

  def verified_payment_account
    verified_stripe_account || verified_gocardless_account
  end

  # One that Stripe lets take payments and pays out to, with nothing it still needs to know overdue or being checked
  def verified_stripe_account
    return unless stripe_user_id

    account = JSON.parse(Stripe::Account.retrieve(stripe_user_id, StripeOpts.call).to_json)
    "stripe:#{stripe_user_id}" if account['charges_enabled'] && account['payouts_enabled'] && account.dig('requirements', 'disabled_reason').blank?
  rescue Stripe::PermissionError, Stripe::InvalidRequestError
    # The organisation has disconnected Dandelion from its Stripe account since
    nil
  rescue Stripe::StripeError => e
    ErrorReporting.capture_exception(e)
    nil
  end

  def verified_gocardless_account
    creditor = gocardless_creditor
    gocardless_account(creditor) if creditor&.verification_status == 'successful'
  end

  def gocardless_account(creditor)
    "gocardless:#{creditor.id}" if creditor
  end

  # Whose access token it is
  def gocardless_creditor
    return unless gocardless_access_token

    GoCardlessPro::Client.new(access_token: gocardless_access_token).creditors.list.records.first
  rescue GoCardlessPro::Error
    # The access token isn't a working one
    nil
  rescue Faraday::Error => e
    ErrorReporting.capture_exception(e)
    nil
  end
end
