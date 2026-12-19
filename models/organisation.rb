class Organisation
  REFERRAL_REWARD_THRESHOLD = Money.new(100_00, 'GBP').freeze
  # Referrals made before the reward became £100 (with no referred_at) keep the €100 they were offered
  LEGACY_REFERRAL_REWARD_THRESHOLD = Money.new(100_00, 'EUR').freeze
  MAILGUN_WEBHOOK_MAX_TIMESTAMP_AGE = 15.minutes

  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  include SlugLookup

  extend Dragonfly::Model
  include OrganisationFields
  include OrganisationPaymentMethods
  include OrganisationAssociations
  include OrganisationAccounting
  include OrganisationAccessControl
  include OrganisationMonthlyDonations
  include OrganisationEvm
  include OrganisationValidation
  include FeedbackSummaries
  include OrganisationAtproto
  include OrganisationCalendarImports
  include OrganisationListingFilters
  include Geocoded
  include EvmTransactions
  include SpringCleaning
  include StripeWebhooks
  include PaypalWebhooks
  include ImportFromCsv
  include ImageWithValidation
  include AnalyticsProviders
  include Searchable

  def self.fs(slug)
    find_by(slug: slug)
  end

  def self.prewarmed_image_derivative_sizes
    %w[200x200 400x400 500x500#]
  end

  def self.prewarm_opengraph_image_derivative?
    true
  end

  def self.search_fields
    %w[name slug intro_text]
  end

  # Its Atlas Search index maps name and slug as autocomplete too, so searches match the start of a word in them (Searchable)
  def self.autocomplete_fields
    %w[name slug]
  end

  def self.search_scope
    all
  end

  def self.feedback_summaries_scope
    Organisation.all
  end

  def feedback_summaries_source
    public_event_feedbacks.and(deleted_at: nil)
  end

  def feedback_summary_log_label
    name
  end

  def feedback_summary_prompt
    "Provide a one-paragraph summary of the feedback on the events of this organisation, #{name}. Focus on the positives. #{FeedbackSummaries::SUMMARY_INSTRUCTIONS} The feedback:\n\n#{feedback_summaries_source.joined}"
  end

  def self.secret_fields
    %w[stripe_sk mollie_api_key paypal_secret gocardless_access_token gocardless_endpoint_secret patreon_client_secret patreon_refresh_token mailgun_api_key mailgun_webhook_signing_key]
  end

  def self.protected_attributes
    %w[
      paid_up paid_up_fraction unsanitized_ok experimental
      stripe_connect_json stripe_account_json stripe_platform stripe_customer_id card_last4
      contribution_not_required can_set_contribution fixed_contribution_gbp percent_requested
      hide_from_homepage allow_iframes psychedelic allow_purchase_url no_referrer referred_at
      contribution_requested_gbp_cache contribution_paid_gbp_cache
      followers_count subscribed_accounts_count monthly_donors_count monthly_donations_count
      feedback_summary feedback_summary_last_refreshed_at feedback_summary_requested_at feedback_summary_failed_at
      calendar_import_last_synced_at calendar_import_last_sync_error calendar_import_feed_calendar_names atproto_did atproto_handle atproto_app_password
      patreon_sync_error gocardless_sync_error
    ]
  end

  def self.assignable_foreign_keys
    %w[referrer_id]
  end

  def to_param
    slug
  end

  def set_counts
    Organisation.set_counts(Organisation.and(id: id))
    reload
  end

  # The counts set_counts keeps
  COUNT_FIELDS = %w[followers_count subscribed_accounts_count monthly_donors_count monthly_donations_count].freeze

  # Recounts the followers, subscribed accounts, monthly donors and monthly donations total of the given organisations
  # (all of them by default) with a query each across them all, rather than several per organisation, and writes only
  # the counts that changed. The donations total is added up in Ruby, as it converts currencies at our exchange rates
  def self.set_counts(organisations = Organisation.all)
    current = organisations.pluck(:id, *COUNT_FIELDS).to_h { |id, *counts| [id, COUNT_FIELDS.zip(counts).to_h] }
    ids = current.keys

    followers = Organisationship.collection.aggregate([
      { '$match' => { 'organisation_id' => { '$in' => ids } } },
      { '$group' => { '_id' => '$organisation_id', 'count' => { '$sum' => 1 } } }
    ]).to_h { |doc| [doc['_id'], doc['count']] }

    subscribed = Account.collection.aggregate([
      { '$match' => { 'subscribed_organisation_ids_cache' => { '$in' => ids }, 'unsubscribed' => false } },
      # Once per account, as counting accounts by the cache would, should an id be in it twice
      { '$project' => { 'organisation_id' => { '$setUnion' => ['$subscribed_organisation_ids_cache'] } } },
      { '$unwind' => '$organisation_id' },
      { '$match' => { 'organisation_id' => { '$in' => ids } } },
      { '$group' => { '_id' => '$organisation_id', 'count' => { '$sum' => 1 } } }
    ]).to_h { |doc| [doc['_id'], doc['count']] }

    donor_rows = Organisationship.and(:organisation_id.in => ids, :monthly_donation_method.ne => nil)
                                 .pluck(:organisation_id, :account_id, :monthly_donation_amount, :monthly_donation_currency)
                                 .group_by(&:first)
    # Donors whose accounts still exist, as monthly_donors finds them
    donor_account_ids = Account.in(id: donor_rows.values.flatten(1).map(&:second).uniq).pluck(:id).to_set

    operations = current.filter_map do |id, counts|
      rows = donor_rows[id] || []
      new_counts = {
        'followers_count' => followers[id] || 0,
        'subscribed_accounts_count' => subscribed[id] || 0,
        'monthly_donors_count' => rows.map(&:second).uniq.count { |account_id| donor_account_ids.include?(account_id) },
        'monthly_donations_count' => fields['monthly_donations_count'].mongoize(monthly_donations_total(rows.map { |row| row.last(2) }))
      }
      next if new_counts == counts

      { update_one: { filter: { _id: id }, update: { '$set' => new_counts } } }
    end
    Organisation.collection.bulk_write(operations, ordered: false) if operations.any?
    operations.size
  end

  # The total of monthly donations, from [amount, currency] pairs: formatted when above zero, otherwise as it comes
  def self.monthly_donations_total(rows)
    total = rows.map do |amount, currency|
      next Money.new(0, 'GBP') if amount.nil? || currency.blank?

      Money.new(amount * 100, currency)
    end.sum
    total > 0 ? total.format(no_cents: true) : total
  end

  # Over a year old, with no image, no more than one follower (the account that made it), and nothing else in any
  # association but notifications
  def self.spring_clean
    candidates = without_associated(Organisation.and(:created_at.lt => 1.year.ago, :image_uid.in => [nil, '']),
                                    ignore: %i[organisationships notifications_as_notifiable])
    more_followers = Organisationship.collection.aggregate([
                                                             { '$match' => { organisation_id: { '$in' => candidates.pluck(:id) } } },
                                                             { '$group' => { _id: '$organisation_id', count: { '$sum' => 1 } } },
                                                             { '$match' => { count: { '$gt' => 1 } } }
                                                           ]).map { |group| group['_id'] }
    candidates.and(:id.nin => more_followers).order('created_at asc')
  end

  def self.currencies
    CURRENCY_OPTIONS
  end

  def self.lead
    find_by(slug: ENV['LEAD_ORG_SLUG'])
  end

  def free_mailgun?(excluding_pmail: nil)
    pmails_scope = pmails.and(:mailable_type.ne => 'Event', :requested_send_at.gte => 1.month.ago)
    pmails_scope = pmails_scope.and(:id.ne => excluding_pmail.id) if excluding_pmail
    organisationships.count <= ENV['MAILGUN_FREE_SUBSCRIBER_LIMIT'].to_i && !pmails_scope.exists?
  end

  def mailgun_enabled?
    mailgun_api_key || free_mailgun?
  end

  def banned_emails_a
    banned_emails ? banned_emails.split("\n").map { |email| email.strip.downcase }.reject(&:empty?) : []
  end

  def admin_events
    events_including_cohosted.without_heavy_fields.order('start_time desc')
  end

  # The latest completed orders for every event the organisation hosts or cohosts, for Zapier's organisation-wide
  # Order Confirmed trigger, so new events need no new Zap. Ordered by when they completed rather than were created, so
  # an order whose payment confirms days later (GoCardless) still reaches the top of the feed; orders from before
  # completed_at existed sort last, newest first, so the same ones fill the end of the feed on every poll
  def admin_orders(limit: 100)
    Order.complete.and(:event_id.in => events_including_cohosted.hinted(Event::HOSTS_INDEX).pluck(:id)).includes(:account, :event).order(completed_at: :desc, created_at: :desc).limit(limit)
  end

  # A local group's option in the events page's Location select, which is also what's geocoded when it's picked:
  # near_select_suffix (e.g. ', UK') narrows a place's name to the organisation's country, but a group named after a
  # country (Portugal) already says where it is, and 'Portugal, UK' is somewhere else
  def near_select_option(local_group_name)
    return local_group_name if ISO3166::Country.find_country_by_any_name(local_group_name)

    "#{local_group_name}#{near_select_suffix}"
  end

  def recent_followers
    organisationships.only(:account_id, :created_at).includes(:account).and(:created_at.gte => 1.day.ago).order('created_at desc')
  end

  after_create do
    notifications_as_notifiable.create! circle: account, type: 'created_organisation'

    organisationships.create account: account, admin: true, receive_feedback: true
    if (dandelion = Organisation.find_by(slug: 'dandelion'))
      dandelion.organisationships.create account: account
    end
  end

  after_save do
    events.each(&:set_browsable) if saved_change_to_paid_up?
  end

  def stripe_webhook_url
    "#{ENV['BASE_URI']}/o/#{slug}/stripe_webhook"
  end

  # Only the organisation's own key: Dandelion's (MAILGUN_WEBHOOK_SIGNING_KEY) signs events for every organisation, so
  # accepting it here would let an event signed for one organisation be replayed to another's webhook
  def mailgun_webhook_authentic?(signature)
    signing_key = mailgun_webhook_signing_key
    return false if signing_key.blank? || !signature.is_a?(Hash)

    timestamp = signature['timestamp'].to_s
    token = signature['token'].to_s
    provided = signature['signature'].to_s
    return false if timestamp.blank? || token.blank? || provided.blank?

    age = Time.now.to_i - Integer(timestamp)
    return false unless age.between?(-1.minute.to_i, MAILGUN_WEBHOOK_MAX_TIMESTAMP_AGE.to_i)

    expected = OpenSSL::HMAC.hexdigest(OpenSSL::Digest.new('SHA256'), signing_key, "#{timestamp}#{token}")
    ActiveSupport::SecurityUtils.secure_compare(expected, provided)
  rescue ArgumentError, TypeError
    false
  end

  # The email templates an organisation starts with are saved in the language it was made in. Until it changes one,
  # it reads in the language of whoever it's for (the recipient's, in Mailer.deliver), as a template is the same text
  # as a language's default
  EMAIL_TEMPLATE_FIELDS = %w[ticket_email_title ticket_email_greeting recording_email_title recording_email_greeting reminder_email_title reminder_email_body feedback_email_title feedback_email_body].freeze
  EMAIL_TEMPLATE_FIELDS.each do |field|
    define_method(field) do
      value = super()
      if value && Translation::LOCALES.keys.any? { |locale| value == I18n.t("models.organisation.#{field}_default", locale: locale) }
        send("#{field}_default")
      else
        value
      end
    end
  end

  def ticket_email_title_default
    I18n.t('models.organisation.ticket_email_title_default')
  end

  def ticket_email_greeting_default
    I18n.t('models.organisation.ticket_email_greeting_default')
  end

  def recording_email_title_default
    I18n.t('models.organisation.recording_email_title_default')
  end

  def recording_email_greeting_default
    I18n.t('models.organisation.recording_email_greeting_default')
  end

  def reminder_email_title_default
    I18n.t('models.organisation.reminder_email_title_default')
  end

  def reminder_email_body_default
    I18n.t('models.organisation.reminder_email_body_default')
  end

  def feedback_email_title_default
    I18n.t('models.organisation.feedback_email_title_default')
  end

  def feedback_email_body_default
    I18n.t('models.organisation.feedback_email_body_default')
  end

  def payment_method?
    EventPaymentMethod.all.any? { |pm| pm.org_condition&.call(self) }
  end

  def stripe_connect?
    stripe_connected? && !stripe_pk
  end

  def referral_reward_threshold
    referred_at ? REFERRAL_REWARD_THRESHOLD : LEGACY_REFERRAL_REWARD_THRESHOLD
  end

  def referral_revenue
    target_currency = referral_reward_threshold.currency
    to_target = lambda { |amount, currency|
      begin
        Money.new((amount || 0) * 100, currency).exchange_to(target_currency).cents
      rescue Money::Bank::UnknownRate, Money::Currency::UnknownCurrency
        0
      end
    }

    event_ids = events.pluck(:id)
    cents = Donation.and(:event_id.in => event_ids, payment_completed: true, application_fee_paid_to_dandelion: true).sum { |d| to_target.call(d.amount, d.currency) }
    cents += organisation_contributions.and(payment_completed: true).sum { |oc| to_target.call(oc.amount, oc.currency) }
    Money.new(cents, target_currency)
  end

  def donations_to_dandelion?
    stripe_connect? && !paid_up
  end

  def stripe_connect_platform
    stripe_platform || StripePlatform::LEGACY
  end

  # Whether the organisation's Stripe account is connected to a Dandelion platform that's taking payments: once the
  # legacy platform closes, organisations still on it count as not connected
  def stripe_connected?
    stripe_connect_json.present? && !(stripe_connect_platform == StripePlatform::LEGACY && StripePlatform.legacy_closed?)
  end

  # Connected to the legacy platform while the current one is taking payments, so asked to reconnect
  def stripe_reconnect_needed?
    stripe_connected? && StripePlatform.split? && stripe_connect_platform == StripePlatform::LEGACY
  end

  # Stripe options for the connected account, with its platform's key
  def stripe_connect_opts
    StripePlatform.opts(stripe_connect_platform, stripe_account: stripe_user_id)
  end

  def stripe_user_id
    return unless stripe_connect_json

    JSON.parse(stripe_connect_json)['stripe_user_id']
  end

  def stripe_account_name
    return unless stripe_account_json

    j = JSON.parse(stripe_account_json)
    j.dig('business_profile', 'name') ||
      j.dig('settings', 'dashboard', 'display_name') ||
      j['display_name']
  end

  def send_followers_csv(account)
    csv = CSV.generate do |csv|
      csv << %w[name firstname lastname email unsubscribed created_at monthly_donation_method monthly_donation_amount monthly_donation_currency monthly_donation_start_date]
      organisationships.each do |organisationship|
        csv << [
          organisationship.account.name,
          organisationship.account.firstname,
          organisationship.account.lastname,
          Organisation.admin?(self, account) ? organisationship.account.email : '',
          (1 if organisationship.unsubscribed),
          organisationship.created_at.to_fs(:db_local),
          organisationship.monthly_donation_method,
          organisationship.monthly_donation_amount,
          organisationship.monthly_donation_currency,
          organisationship.monthly_donation_start_date
        ]
      end
    end

    Mailer.deliver(:csv, to: account, subject: -> { I18n.t('models.organisation.csv_export_subject') }, attachments: { 'followers.csv' => csv })
  end
  handle_asynchronously :send_followers_csv
end
