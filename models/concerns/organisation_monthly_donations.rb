module OrganisationMonthlyDonations
  extend ActiveSupport::Concern

  PATREON_API = 'https://www.patreon.com/api/oauth2'.freeze
  # Pledge events that set what a patron pays. Charges (subscription) and cancellations (pledge_delete) don't
  PATREON_PLEDGE_EVENT_TYPES = %w[pledge_start pledge_upgrade pledge_downgrade].freeze

  # Another request held a donor's organisationship lock for longer than RecordLock waits, while recording them
  class DonorBusy < RecordLock::Busy
    attr_reader :organisationship_id

    def initialize(message = nil, organisationship_id: nil)
      super(message)
      @organisationship_id = organisationship_id
    end
  end

  # Monthly donors come from GoCardless or Patreon, or admins record them by hand, which organisations that already
  # have donors can go on doing
  def monthly_donations_enabled?
    (gocardless_subscriptions && gocardless_access_token) || patreon_refresh_token || monthly_donors_count.to_i.positive?
  end

  # Fetches every donor before changing any, so a rejected token or a lookup that fails partway leaves donors as
  # they were. Then records each and clears the donors of this method it didn't record (lapsed, left out by a filter,
  # or not saved), so a sync that stops while writing leaves those it hadn't reached as they were too. It clears only
  # donors it saw before fetching, and only if nothing has recorded their donation since (their revision is the
  # same), as GoCardless's webhook can record a donor while the sync waits on GoCardless. It clears each holding the
  # organisationship's lock, as record_monthly_donor records each holding it, so a webhook saving a donor when the sync
  # reaches them finishes first, and the sync sees its new revision. A donor whose lock it can't get is left as they
  # were until the next sync, rather than stopping this sync and the nightly errand's syncs of the organisations after
  # this one. Likewise an active donor whose lock it can't get while recording them (a webhook saving them, say) is
  # left as they were, and isn't cleared even if their lock is free by then, while the sync records the others
  def sync_monthly_donors(method, errors:, rejected:, rejected_message:)
    donors_before = organisationships.and(monthly_donation_method: method).pluck(:id, :monthly_donation_revision)

    begin
      donations = yield
    rescue *errors => e
      set("#{method.downcase}_sync_error": rejected.any? { |error| e.is_a?(error) } ? rejected_message : e.message)
      ErrorReporting.capture_exception(e, context: { organisation_id: id.to_s, source: method.downcase })
      return
    end

    recorded_ids = donations.filter_map do |donation|
      record_monthly_donor(method: method, **donation)&.id
    rescue DonorBusy => e
      ErrorReporting.capture_exception(e, context: { organisation_id: id.to_s, organisationship_id: e.organisationship_id.to_s, source: method.downcase })
      e.organisationship_id
    end

    donors_before.each do |organisationship_id, revision|
      next if recorded_ids.include?(organisationship_id)
      next unless (organisationship = organisationships.find(organisationship_id))

      begin
        lapsed = RecordLock.hold(organisationship) do
          organisationships.and(_id: organisationship_id, monthly_donation_method: method, monthly_donation_revision: revision).find_one_and_update(
            { '$set' => { monthly_donation_method: nil, monthly_donation_amount: nil, monthly_donation_currency: nil,
                          monthly_donation_start_date: nil, monthly_donation_annual: nil } },
            return_document: :before
          )
        end
      rescue RecordLock::Busy => e
        ErrorReporting.capture_exception(e, context: { organisation_id: id.to_s, organisationship_id: organisationship_id.to_s, source: method.downcase })
        next
      end
      send_finished_monthly_donor_notification(lapsed) if lapsed
    end
    set("#{method.downcase}_sync_error": nil)
  end

  # Records the account with this email (made if there's none) as a monthly donor, returning their organisationship,
  # or nil if it wasn't saved. donation has the monthly_donation_ fields without their prefix. It reads, assigns and
  # saves the donation holding the organisationship's lock, as a sync clears lapsed donors holding it: Mongoid saves
  # only the fields that changed from what it read, so a clear between the read and the save (while geocoding a new
  # postcode, say) would leave the fields it thought unchanged cleared. If another request holds the lock too long, it
  # raises DonorBusy, naming the organisationship, so GoCardless retries its webhook and a sync can skip the donor
  def record_monthly_donor(email:, name:, **donation)
    begin
      account = Account.find_by(email: email.downcase.strip) || Account.create!(name: name, email: email)
    rescue Mongoid::Errors::Validations => e
      ErrorReporting.capture_exception(e, context: { email: email, organisation_id: id.to_s, source: donation[:method].downcase })
      return
    end

    organisationship = organisationships.find_by(account: account) || organisationships.create(account: account)
    send_notification = nil
    saved = begin
      RecordLock.hold(organisationship) do
        organisationship.reload if organisationship.persisted?
        send_notification = organisationship.monthly_donation_method.nil?
        organisationship.assign_attributes(donation.transform_keys { |key| :"monthly_donation_#{key}" })
        organisationship.monthly_donation_revision = organisationship.monthly_donation_revision.to_i + 1
        organisationship.save
      end
    rescue RecordLock::Busy => e
      raise DonorBusy.new(e.message, organisationship_id: organisationship.id)
    end
    return unless saved

    send_new_monthly_donor_notification(organisationship) if send_notification
    organisationship
  end

  def sync_with_gocardless
    sync_monthly_donors('GoCardless', errors: [GoCardlessPro::Error, Faraday::Error], rejected: [GoCardlessPro::AuthenticationError],
                                      rejected_message: I18n.t('models.organisation_monthly_donations.gocardless_rejected')) do
      gocardless_donations
    end
  end

  # From GoCardless's webhook, when a subscription is created
  def gocardless_subscribe(subscription_id:)
    client = GoCardlessPro::Client.new(access_token: gocardless_access_token)

    begin
      subscription = client.subscriptions.get(subscription_id)
    rescue GoCardlessPro::InvalidApiUsageError # to handle test webhooks
      return
    end

    donation = gocardless_donation(client, subscription)
    record_monthly_donor(method: 'GoCardless', **donation) if donation
  end

  # Active subscriptions, each with who gives it, for record_monthly_donor
  def gocardless_donations
    client = GoCardlessPro::Client.new(access_token: gocardless_access_token)

    list = client.subscriptions.list(params: { status: 'active' })
    subscriptions = list.records
    after = list.after
    while after
      list = client.subscriptions.list(params: { status: 'active', after: after })
      subscriptions += list.records
      after = list.after
    end
    subscriptions.filter_map { |subscription| gocardless_donation(client, subscription) }
  end

  # The donation for an active subscription, or nil for one that isn't, or that the filter leaves out. An annual
  # subscription counts as a twelfth of it a month. A subscription's name is optional: one without counts as monthly,
  # and a filter leaves it out
  def gocardless_donation(client, subscription)
    return unless subscription.status == 'active'

    name = subscription.name.to_s
    return if gocardless_filter && !name.include?(gocardless_filter)

    mandate = client.mandates.get(subscription.links.mandate)
    customer = client.customers.get(mandate.links.customer)
    annual = name.match?(/\bannual\b/i)
    amount = subscription.amount.to_f / 100
    { email: customer.email, name: "#{customer.given_name} #{customer.family_name}", postcode: customer.postal_code,
      amount: annual ? (amount / 12).round(2) : amount, currency: subscription.currency, start_date: subscription.start_date, annual: annual }
  end

  def patreon_connection
    Faraday.new(url: PATREON_API) do |f|
      f.options.open_timeout = 5
      f.options.timeout = 30
      f.request :url_encoded
      f.response :raise_error
      f.response :json
    end
  end

  # Patreon's creator tokens last a month, and each refresh replaces the refresh token too, so every sync swaps it
  # for a new pair and saves the new refresh token straight away
  def patreon_access_token!
    response = patreon_connection.post('token', grant_type: 'refresh_token', refresh_token: patreon_refresh_token,
                                                client_id: patreon_client_id, client_secret: patreon_client_secret)
    set(patreon_refresh_token: response.body['refresh_token'])
    response.body['access_token']
  end

  # Active patrons, for record_monthly_donor
  def patreon_donations
    conn = patreon_connection
    conn.headers['Authorization'] = "Bearer #{patreon_access_token!}"

    campaign = conn.get('v2/campaigns', 'fields[campaign]' => 'currency').body['data'].first
    return [] unless campaign

    patrons = []
    params = {
      'include' => 'pledge_history',
      'fields[member]' => 'email,full_name,patron_status,pledge_relationship_start,pledge_cadence,currently_entitled_amount_cents',
      'fields[pledge-event]' => 'amount_cents,currency_code,date,type',
      'page[count]' => 500
    }
    loop do
      body = conn.get("v2/campaigns/#{campaign['id']}/members", params).body
      pledge_events = (body['included'] || []).select { |r| r['type'] == 'pledge-event' }.index_by { |r| r['id'] }
      body['data'].each do |member|
        attributes = member['attributes']
        next unless attributes['patron_status'] == 'active_patron' && attributes['email']

        # The member's amounts are in the campaign's currency; their latest pledge event has what they pay, in
        # their own currency
        pledge = (member.dig('relationships', 'pledge_history', 'data') || []).filter_map { |r| pledge_events[r['id']]&.dig('attributes') }
                                                                             .select { |e| PATREON_PLEDGE_EVENT_TYPES.include?(e['type']) && e['amount_cents'] }
                                                                             .max_by { |e| e['date'] }
        amount, currency = pledge ? [pledge['amount_cents'], pledge['currency_code']] : [attributes['currently_entitled_amount_cents'], campaign['attributes']['currency']]
        next unless amount&.positive? && currency

        cadence = [attributes['pledge_cadence'].to_i, 1].max
        start_date = (Date.parse(attributes['pledge_relationship_start']) if attributes['pledge_relationship_start'])
        patrons << { email: attributes['email'], name: attributes['full_name'], amount: (amount.to_f / 100 / cadence).round(2), currency: currency,
                     start_date: start_date, annual: cadence == 12 }
      end
      cursor = body.dig('meta', 'pagination', 'cursors', 'next')
      break unless cursor

      params['page[cursor]'] = cursor
    end
    patrons
  end

  def sync_with_patreon
    sync_monthly_donors('Patreon', errors: [Faraday::Error], rejected: [Faraday::UnauthorizedError, Faraday::BadRequestError],
                                   rejected_message: I18n.t('models.organisation_monthly_donations.patreon_rejected')) do
      patreon_donations
    end
  end

  def send_new_monthly_donor_notification(organisationship)
    Mailer.deliver(
      :new_monthly_donor,
      to: admins_receiving_feedback,
      subject: -> { I18n.t('models.organisation_monthly_donations.new_monthly_donor_subject', name: name, donor: organisationship.account.name) },
      locals: { organisationship: organisationship, organisation: self }
    )
  end

  def send_finished_monthly_donor_notification(organisationship)
    account = organisationship.account
    return unless account

    Mailer.deliver(
      :finished_monthly_donor,
      to: admins_receiving_feedback,
      subject: -> { I18n.t('models.organisation_monthly_donations.finished_monthly_donor_subject', name: name, donor: account.name) },
      locals: { organisationship: organisationship, organisation: self }
    )
  end
end
