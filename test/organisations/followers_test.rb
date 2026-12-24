require_relative '../test_config'

# Followers: monthly donors, from Patreon, GoCardless or by hand, importing and adding them
class OrganisationFollowersTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods

  # A Faraday connection that answers Patreon's token and members requests from stubs: members is a list of
  # [member, pledge events]
  def patreon_connection(members: [], token_status: 200)
    stubs = Faraday::Adapter::Test::Stubs.new
    json = { 'Content-Type' => 'application/json' }
    stubs.post('/api/oauth2/token') do
      [token_status, json, (token_status == 200 ? { access_token: 'access', refresh_token: 'new-refresh' } : { error: 'invalid_grant' }).to_json]
    end
    stubs.get('/api/oauth2/v2/campaigns') { [200, json, { data: [{ id: '1', type: 'campaign', attributes: { currency: 'USD' } }] }.to_json] }
    stubs.get('/api/oauth2/v2/campaigns/1/members') do
      data = members.map.with_index do |(attributes, events), i|
        { id: "m#{i}", type: 'member', attributes: attributes,
          relationships: { pledge_history: { data: events.map.with_index { |_, j| { id: "e#{i}-#{j}", type: 'pledge-event' } } } } }
      end
      included = members.each_with_index.flat_map do |(_, events), i|
        events.map.with_index { |attributes, j| { id: "e#{i}-#{j}", type: 'pledge-event', attributes: attributes } }
      end
      [200, json, { data: data, included: included, meta: { pagination: { cursors: { next: nil } } } }.to_json]
    end
    Faraday.new(url: OrganisationMonthlyDonations::PATREON_API) do |f|
      f.request :url_encoded
      f.response :raise_error
      f.response :json
      f.adapter :test, stubs
    end
  end

  test 'syncing Patreon records active patrons in the currency they pay and clears those who stopped' do
    covers 'organisations/monthly-donors-synced@c49f69', 'organisations/patreon-pledge-currency@991e09'
    create_organisation(currency: 'GBP', patreon_client_id: 'client', patreon_client_secret: 'secret', patreon_refresh_token: 'refresh')
    recorded_by_hand = @organisation.organisationships.create!(account: FactoryBot.create(:account, email: 'jl@example.com'), monthly_donation_method: 'Other',
                                                               monthly_donation_amount: 11.5, monthly_donation_currency: 'GBP', sent_monthly_donation_welcome: true)
    lapsed = @organisation.organisationships.create!(account: FactoryBot.create(:account), monthly_donation_method: 'Patreon',
                                                     monthly_donation_amount: 5, monthly_donation_currency: 'USD', sent_monthly_donation_welcome: true)
    members = [
      [{ email: 'JL@example.com', full_name: 'JL', patron_status: 'active_patron', pledge_relationship_start: '2026-09-14T10:00:00.000+00:00', pledge_cadence: 1, currently_entitled_amount_cents: 800 },
       [{ type: 'pledge_start', amount_cents: 1000, currency_code: 'CAD', date: '2026-09-14T10:00:00.000+00:00' },
        { type: 'subscription', amount_cents: 1000, currency_code: 'CAD', date: '2026-10-01T10:00:00.000+00:00' },
        { type: 'pledge_upgrade', amount_cents: 1150, currency_code: 'CAD', date: '2026-10-10T10:00:00.000+00:00' }]],
      [{ email: 'declined@example.com', full_name: 'Declined', patron_status: 'declined_patron', currently_entitled_amount_cents: 500 }, []]
    ]

    @organisation.stub(:patreon_connection, patreon_connection(members: members)) { @organisation.sync_with_patreon }

    assert_equal ['Patreon', 11.5, 'CAD', Date.new(2026, 9, 14), false],
                 [recorded_by_hand.reload.monthly_donation_method, recorded_by_hand.monthly_donation_amount, recorded_by_hand.monthly_donation_currency,
                  recorded_by_hand.monthly_donation_start_date, recorded_by_hand.monthly_donation_annual]
    assert_nil lapsed.reload.monthly_donation_method
    assert_nil Account.find_by(email: 'declined@example.com')
    assert_equal 'new-refresh', @organisation.reload.patreon_refresh_token
    assert_nil @organisation.patreon_sync_error
  end

  test 'a rejected Patreon refresh token is reported and leaves patrons as they were' do
    create_organisation(currency: 'GBP', patreon_client_id: 'client', patreon_client_secret: 'secret', patreon_refresh_token: 'refresh')
    patron = @organisation.organisationships.create!(account: FactoryBot.create(:account), monthly_donation_method: 'Patreon',
                                                     monthly_donation_amount: 5, monthly_donation_currency: 'USD', sent_monthly_donation_welcome: true)

    @organisation.stub(:patreon_connection, patreon_connection(token_status: 400)) { @organisation.sync_with_patreon }

    assert_equal ['Patreon', 5.0], [patron.reload.monthly_donation_method, patron.monthly_donation_amount]
    assert_includes @organisation.reload.patreon_sync_error, 'refresh token'
    assert_equal 'refresh', @organisation.patreon_refresh_token
  end

  test 'admins can record, update or clear a monthly donor by hand on the followers page, but not one synced from Patreon' do
    covers 'organisations/monthly-donation-by-hand@ec117b'
    create_organisation(currency: 'GBP')
    donor = @organisation.organisationships.create!(account: FactoryBot.create(:account), sent_monthly_donation_welcome: true)
    @organisation.set(monthly_donors_count: 1)
    assert @organisation.monthly_donations_enabled?
    donor_box = "[data-pagelet-url='/organisationships/#{donor.id}/monthly_donation']"

    sign_in(@account)
    visit "/o/#{@organisation.slug}/followers"
    # The amount and currency each save as they change, and the box comes back with what was saved
    find("#{donor_box} input[name='amount']").set('10')
    assert page.has_css? "#{donor_box} input[name='amount'][value^='10']"
    find("#{donor_box} select[name='currency']").find("option[value='USD']").select_option
    assert page.has_css? "#{donor_box} select[name='currency'] option[value='USD'][selected]"
    assert_equal ['Other', 10.0, 'USD'], [donor.reload.monthly_donation_method, donor.monthly_donation_amount, donor.monthly_donation_currency]

    find("#{donor_box} select[name='currency']").find("option[value='GBP']").select_option
    assert page.has_css? "#{donor_box} select[name='currency'] option[value='GBP'][selected]"
    assert_equal 'GBP', donor.reload.monthly_donation_currency
    @organisation.set_counts
    assert_equal '£10', @organisation.reload.monthly_donations_count

    find("#{donor_box} input[name='amount']").set('')
    assert page.has_css? "#{donor_box} input[name='amount']:not([value^='10'])"
    assert_equal [nil, nil], [donor.reload.monthly_donation_method, donor.monthly_donation_amount]
    refute donor.monthly_donor?

    patron = @organisation.organisationships.create!(account: FactoryBot.create(:account), monthly_donation_method: 'Patreon',
                                                     monthly_donation_amount: 8, monthly_donation_currency: 'USD', sent_monthly_donation_welcome: true)
    visit "/o/#{@organisation.slug}/followers"
    within("[data-pagelet-url='/organisationships/#{patron.id}/monthly_donation']") do
      assert page.has_content? 'via Patreon'
      assert page.has_no_field? 'amount'
    end
  end

  test "a monthly donation recorded by hand without a currency the form offers takes the organisation's" do
    covers_route 'POST /organisationships/:id/monthly_donation'
    create_organisation(currency: 'GBP')
    donor = @organisation.organisationships.create!(account: FactoryBot.create(:account), sent_monthly_donation_welcome: true)
    @organisation.set(monthly_donors_count: 1)
    sign_in_with_rack(@account)

    [{}, { currency: 'XYZ' }].each do |currency|
      post "/organisationships/#{donor.id}/monthly_donation", amount: '10', **currency
      assert_equal 200, last_response.status
      assert_equal ['Other', 10.0, 'GBP'], [donor.reload.monthly_donation_method, donor.monthly_donation_amount, donor.monthly_donation_currency]
    end
  end

  test 'a monthly donation synced from Patreon cannot be changed by hand' do
    covers 'organisations/monthly-donation-by-hand@ec117b'
    covers_route 'GET /organisationships/:id/monthly_donation'
    create_organisation(currency: 'GBP')
    @organisation.set(monthly_donors_count: 1)
    sign_in_with_rack(@account)

    patron = @organisation.organisationships.create!(account: FactoryBot.create(:account), monthly_donation_method: 'Patreon',
                                                     monthly_donation_amount: 8, monthly_donation_currency: 'USD', sent_monthly_donation_welcome: true)
    get "/organisationships/#{patron.id}/monthly_donation"
    assert_includes last_response.body, 'via Patreon'
    refute_includes last_response.body, "/organisationships/#{patron.id}/monthly_donation"

    post "/organisationships/#{patron.id}/monthly_donation", amount: '10'
    assert_equal 403, last_response.status
    assert_equal ['Patreon', 8.0], [patron.reload.monthly_donation_method, patron.monthly_donation_amount]
  end

  test 'admins can filter members by how they donate monthly' do
    create_organisation
    { 'patron@example.com' => 'Patreon', 'direct-debit@example.com' => 'GoCardless', 'follower@example.com' => nil }.each do |email, method|
      @organisation.organisationships.create!(account: FactoryBot.create(:account, email: email), monthly_donation_method: method,
                                              monthly_donation_amount: (5 if method), monthly_donation_currency: ('GBP' if method), sent_monthly_donation_welcome: true)
    end
    sign_in_with_rack(@account)

    { 'Patreon' => ['patron@example.com'], 'All' => ['patron@example.com', 'direct-debit@example.com'], 'None' => ['follower@example.com'],
      '' => ['patron@example.com', 'direct-debit@example.com', 'follower@example.com'] }.each do |filter, emails|
      get "/o/#{@organisation.slug}/followers", monthly_donor: filter
      assert_equal emails.sort, %w[patron@example.com direct-debit@example.com follower@example.com].select { |e| last_response.body.include?(e) }.sort, filter
    end
  end

  test 'importing followers from a CSV' do
    create_organisation
    utf16 = "\uFEFFName\tEmail\nAlice\t Alice@example.com \n\t\n".encode(Encoding::UTF_16LE).b
    csv = ImportFromCsv.sanitize(utf16)
    assert_nil ImportFromCsv.error(csv)
    @organisation.import_from_csv_without_delay(csv, :organisationships)
    alice = Account.find_by(email: 'alice@example.com')
    assert_equal 'Alice', alice.name
    assert @organisation.organisationships.find_by(account: alice)

    assert_equal 'The CSV needs a column headed email', ImportFromCsv.error("Name,Email Address\nBob,bob@example.com\n")
    assert_equal "The CSV couldn't be read (there's a problem on line 2)", ImportFromCsv.error("Name,Email\nBob,\"bob\"@example.com\n")
  end

  # GoCardless's API client, answering with these active subscriptions, each [subscription, customer], and with
  # started ones, which it gives by id but doesn't list, as they began after the sync listed subscriptions
  def gocardless_client(subscriptions, started: [])
    records = subscriptions.map(&:first)
    customers = (subscriptions + started).to_h { |subscription, customer| [subscription.links.mandate, customer] }
    by_id = (subscriptions + started).to_h { |subscription, _| [subscription.id, subscription] }
    list = api_object(records: records, after: nil)
    subscriptions_service = Object.new
    subscriptions_service.define_singleton_method(:list) { |params:| params[:status] == 'active' ? list : raise }
    subscriptions_service.define_singleton_method(:get) { |id| by_id.fetch(id) }
    mandates = customers.keys.to_h { |id| [id, api_object(links: api_object(customer: id))] }
    mandates_service = Object.new
    mandates_service.define_singleton_method(:get) { |id| mandates.fetch(id) }
    customers_service = Object.new
    customers_service.define_singleton_method(:get) { |id| customers.fetch(id) }
    api_object(subscriptions: subscriptions_service, mandates: mandates_service, customers: customers_service)
  end

  def gocardless_subscription(id, amount:, currency:, name: 'Monthly donation')
    api_object(id: "SB#{id}", status: 'active', name: name, amount: amount, currency: currency, start_date: '2026-09-01', links: api_object(mandate: "MD#{id}"))
  end

  test "a GoCardless sync doesn't clear donors GoCardless's webhook records while it runs" do
    covers 'organisations/gocardless-subscribed-during-sync@84fa1e'
    create_organisation(currency: 'GBP', gocardless_access_token: 'token', gocardless_subscriptions: true)
    lapsed, = %w[lapsed returning].map do |name|
      @organisation.organisationships.create!(account: FactoryBot.create(:account, name: name.capitalize, email: "#{name}@example.com"), monthly_donation_method: 'GoCardless',
                                              monthly_donation_amount: 5, monthly_donation_currency: 'GBP', sent_monthly_donation_welcome: true)
    end
    customer = ->(name) { api_object(given_name: name.capitalize, family_name: 'Donor', email: "#{name}@example.com", postal_code: nil) }
    # Someone new, and the returning donor, whose old subscription ended, start subscriptions after the sync lists them
    client = gocardless_client([[gocardless_subscription(1, amount: 1000, currency: 'GBP'), customer.call('listed')]],
                               started: [[gocardless_subscription(2, amount: 1500, currency: 'GBP'), customer.call('new')],
                                         [gocardless_subscription(3, amount: 2000, currency: 'GBP'), customer.call('returning')]])
    # GoCardless's webhook for each arrives while the sync looks up the first customer
    get = client.customers.method(:get)
    webhooks = %w[SB2 SB3]
    organisation_id = @organisation.id
    client.customers.define_singleton_method(:get) do |id|
      webhooks.shift(2).each { |subscription_id| Organisation.find(organisation_id).gocardless_subscribe(subscription_id: subscription_id) } if id == 'MD1'
      get.call(id)
    end

    emails = recorded_emails { GoCardlessPro::Client.stub(:new, client) { @organisation.sync_with_gocardless } }

    assert_empty webhooks
    donation = ->(email) { @organisation.organisationships.find_by(account: Account.find_by(email: email)).then { |o| [o.monthly_donation_method, o.monthly_donation_amount] } }
    assert_equal ['GoCardless', 10.0], donation.call('listed@example.com')
    assert_equal ['GoCardless', 15.0], donation.call('new@example.com')
    assert_equal ['GoCardless', 20.0], donation.call('returning@example.com')
    assert_nil lapsed.reload.monthly_donation_method
    assert_nil lapsed.monthly_donation_amount
    assert_equal ["Monthly donation ended for #{@organisation.name}: Lapsed"], emails.map(&:subject_line).grep(/ended/)
  end

  test "a GoCardless sync doesn't clear a returning donor whose webhook is still saving them" do
    covers 'organisations/gocardless-subscribed-during-sync@84fa1e'
    create_organisation(currency: 'GBP', gocardless_access_token: 'token', gocardless_subscriptions: true)
    returning = @organisation.organisationships.create!(account: FactoryBot.create(:account, name: 'Returning', email: 'returning@example.com'), monthly_donation_method: 'GoCardless',
                                                        monthly_donation_amount: 5, monthly_donation_currency: 'GBP', sent_monthly_donation_welcome: true)
    event = create_event(monthly_donors_only: true)
    assert event.monthly_donor?(returning.account)
    # The returning donor's old subscription ended, and they start one for the same amount, from a new postcode, after
    # the sync lists subscriptions
    client = gocardless_client([[gocardless_subscription(1, amount: 1000, currency: 'GBP'),
                                 api_object(given_name: 'Listed', family_name: 'Donor', email: 'listed@example.com', postal_code: nil)]],
                               started: [[gocardless_subscription(2, amount: 500, currency: 'GBP'),
                                          api_object(given_name: 'Returning', family_name: 'Donor', email: 'returning@example.com', postal_code: 'SW1A 1AA')]])
    geocoding = Queue.new
    release = Queue.new
    search = Geocoder.method(:search)
    # The webhook's save waits while geocoding the new postcode, until the sync tries to clear the returning donor
    pausing_search = lambda do |*args, **options|
      geocoding << true
      flunk 'the sync never tried to take the returning donor\'s lock' unless release.pop(timeout: 10)
      search.call(*args, **options)
    end
    acquire = RecordLock.method(:acquire)
    main = Thread.current
    acquiring = lambda do |key, deadline|
      release << true if Thread.current == main && key == "Organisationship:#{returning.id}"
      acquire.call(key, deadline)
    end
    webhook = nil
    get = client.customers.method(:get)
    organisation_id = @organisation.id
    client.customers.define_singleton_method(:get) do |id|
      if id == 'MD1' && !webhook
        webhook = Thread.new { Organisation.find(organisation_id).gocardless_subscribe(subscription_id: 'SB2') }
        raise 'the webhook never reached geocoding' unless geocoding.pop(timeout: 10) || !webhook.alive?
      end
      get.call(id)
    end

    emails = recorded_emails do
      GoCardlessPro::Client.stub(:new, client) do
        Geocoder.stub(:search, pausing_search) do
          RecordLock.stub(:acquire, acquiring) do
            @organisation.sync_with_gocardless
            # Without the lock the sync never waits for the webhook, which saves after the sync clears the donor
            release << true
            assert webhook.join(30), 'the webhook never finished'
          end
        end
      end
    end

    returning.reload
    assert_equal ['GoCardless', 5.0, 'GBP', 'SW1A 1AA'],
                 [returning.monthly_donation_method, returning.monthly_donation_amount, returning.monthly_donation_currency, returning.monthly_donation_postcode]
    assert_equal Date.new(2026, 9, 1), returning.monthly_donation_start_date
    assert event.monthly_donor?(returning.account)
    assert_nil event.booking_restriction(returning.account)
    assert_empty emails.map(&:subject_line).grep(/ended/)
  end

  test "a GoCardless sync skips a lapsed donor whose lock it can't get, and clears the others" do
    create_organisation(currency: 'GBP', gocardless_access_token: 'token', gocardless_subscriptions: true)
    held, lapsed = %w[held lapsed].map do |name|
      @organisation.organisationships.create!(account: FactoryBot.create(:account, name: name.capitalize, email: "#{name}@example.com"), monthly_donation_method: 'GoCardless',
                                              monthly_donation_amount: 5, monthly_donation_currency: 'GBP', sent_monthly_donation_welcome: true)
    end
    client = gocardless_client([[gocardless_subscription(1, amount: 1000, currency: 'GBP'),
                                 api_object(given_name: 'Listed', family_name: 'Donor', email: 'listed@example.com', postal_code: nil)]])
    # Another request holds the first donor's lock for the whole sync
    taken = Queue.new
    release = Queue.new
    holder = Thread.new { RecordLock.hold(held) { taken << true; release.pop(timeout: 30) } }
    assert taken.pop(timeout: 5)
    reported = []

    emails = recorded_emails do
      GoCardlessPro::Client.stub(:new, client) do
        RecordLock.stub(:wait, 0.2) do
          ErrorReporting.stub(:capture_exception, ->(error, context: nil, **) { reported << [error.class, context[:organisationship_id]] }) do
            @organisation.sync_with_gocardless
          end
        end
      end
    end
    release << true
    holder.join

    assert_equal [[RecordLock::Busy, held.id.to_s]], reported
    assert_equal ['GoCardless', 5.0], [held.reload.monthly_donation_method, held.monthly_donation_amount]
    assert_nil lapsed.reload.monthly_donation_method
    assert_equal 'GoCardless', @organisation.organisationships.find_by(account: Account.find_by(email: 'listed@example.com')).monthly_donation_method
    assert_nil @organisation.reload.gocardless_sync_error
    assert_equal ["Monthly donation ended for #{@organisation.name}: Lapsed"], emails.map(&:subject_line).grep(/ended/)
  end

  test "a GoCardless sync skips an active donor whose lock it can't get, and records and clears the others" do
    create_organisation(currency: 'GBP', gocardless_access_token: 'token', gocardless_subscriptions: true)
    held, second, lapsed = %w[held second lapsed].map do |name|
      @organisation.organisationships.create!(account: FactoryBot.create(:account, name: name.capitalize, email: "#{name}@example.com"), monthly_donation_method: 'GoCardless',
                                              monthly_donation_amount: 5, monthly_donation_currency: 'GBP', sent_monthly_donation_welcome: true)
    end
    customer = ->(name) { api_object(given_name: name.capitalize, family_name: 'Donor', email: "#{name}@example.com", postal_code: nil) }
    client = gocardless_client([[gocardless_subscription(1, amount: 1000, currency: 'GBP'), customer.call('held')],
                                [gocardless_subscription(2, amount: 1500, currency: 'GBP'), customer.call('second')]])
    # Another request holds the first listed donor's lock while the sync records them, and lets it go as soon as the
    # sync gives up on them, so it's free again by the time the sync clears lapsed donors
    taken = Queue.new
    release = Queue.new
    holder = Thread.new { RecordLock.hold(held) { taken << true; release.pop(timeout: 30) } }
    assert taken.pop(timeout: 5)
    reported = []
    reporting = lambda do |error, context: nil, **|
      reported << [error.class, context[:organisationship_id]]
      release << true
      holder.join
    end

    emails = recorded_emails do
      GoCardlessPro::Client.stub(:new, client) do
        RecordLock.stub(:wait, 0.2) do
          ErrorReporting.stub(:capture_exception, reporting) { @organisation.sync_with_gocardless }
        end
      end
    end
    release << true
    holder.join

    assert_equal [[OrganisationMonthlyDonations::DonorBusy, held.id.to_s]], reported
    assert_equal ['GoCardless', 5.0], [held.reload.monthly_donation_method, held.monthly_donation_amount]
    assert_equal ['GoCardless', 15.0], [second.reload.monthly_donation_method, second.monthly_donation_amount]
    assert_nil lapsed.reload.monthly_donation_method
    assert_nil @organisation.reload.gocardless_sync_error
    assert_equal ["Monthly donation ended for #{@organisation.name}: Lapsed"], emails.map(&:subject_line).grep(/ended/)
  end

  test 'syncing GoCardless records active subscribers as monthly donors and clears those who stopped' do
    covers 'organisations/monthly-donors-synced@c49f69'
    create_organisation(currency: 'GBP', gocardless_access_token: 'token', gocardless_subscriptions: true)
    lapsed = @organisation.organisationships.create!(account: FactoryBot.create(:account), monthly_donation_method: 'GoCardless',
                                                     monthly_donation_amount: 5, monthly_donation_currency: 'GBP', sent_monthly_donation_welcome: true)
    existing = FactoryBot.create(:account, email: 'existing@example.com')
    client = gocardless_client([
                                 [gocardless_subscription(1, amount: 1000, currency: 'GBP'),
                                  api_object(given_name: 'Ex', family_name: 'Isting', email: ' Existing@example.com ', postal_code: nil)],
                                 [gocardless_subscription(2, amount: 12_000, currency: 'EUR', name: 'Annual donation'),
                                  api_object(given_name: 'New', family_name: 'Donor', email: 'new.donor@example.com', postal_code: nil)]
                               ])

    GoCardlessPro::Client.stub(:new, client) { @organisation.sync_with_gocardless }

    organisationship = @organisation.organisationships.find_by(account: existing)
    assert_equal ['GoCardless', 10.0, 'GBP'], [organisationship.monthly_donation_method, organisationship.monthly_donation_amount, organisationship.monthly_donation_currency]
    new_donor = @organisation.organisationships.find_by(account: Account.find_by(email: 'new.donor@example.com'))
    # An annual subscription counts as a twelfth of it a month
    assert_equal ['GoCardless', 10.0, 'EUR'], [new_donor.monthly_donation_method, new_donor.monthly_donation_amount, new_donor.monthly_donation_currency]
    assert new_donor.monthly_donation_annual
    assert_nil lapsed.reload.monthly_donation_method
    assert_nil lapsed.monthly_donation_amount
  end

  test 'a GoCardless subscription with no name counts as monthly, from the nightly sync or the webhook, and a filter leaves it out' do
    create_organisation(currency: 'GBP', gocardless_access_token: 'token', gocardless_subscriptions: true)
    subscriptions = [
      [gocardless_subscription(1, amount: 1000, currency: 'GBP', name: nil),
       api_object(given_name: 'Un', family_name: 'Named', email: 'unnamed@example.com', postal_code: nil)],
      [gocardless_subscription(2, amount: 12_000, currency: 'GBP', name: 'Annual donation'),
       api_object(given_name: 'An', family_name: 'Nual', email: 'annual@example.com', postal_code: nil)],
      [gocardless_subscription(3, amount: 1500, currency: 'GBP', name: nil),
       api_object(given_name: 'Web', family_name: 'Hook', email: 'webhook@example.com', postal_code: nil)]
    ]
    client = gocardless_client(subscriptions.first(2))
    donor = ->(email) { @organisation.organisationships.find_by(account: Account.find_by(email: email)) }
    donation = ->(email) { [donor.call(email).monthly_donation_method, donor.call(email).monthly_donation_amount, donor.call(email).monthly_donation_annual] }

    GoCardlessPro::Client.stub(:new, client) { @organisation.sync_with_gocardless }

    assert_nil @organisation.reload.gocardless_sync_error
    assert_equal ['GoCardless', 10.0, false], donation.call('unnamed@example.com')
    assert_equal ['GoCardless', 10.0, true], donation.call('annual@example.com')

    GoCardlessPro::Client.stub(:new, gocardless_client(subscriptions)) { @organisation.gocardless_subscribe(subscription_id: 'SB3') }

    assert_equal ['GoCardless', 15.0, false], donation.call('webhook@example.com')

    # A filter leaves out a subscription with no name, from the sync or the webhook
    @organisation.update!(gocardless_filter: 'Annual')
    donor.call('webhook@example.com').set(monthly_donation_method: nil, monthly_donation_amount: nil)
    GoCardlessPro::Client.stub(:new, gocardless_client(subscriptions)) do
      @organisation.sync_with_gocardless
      @organisation.gocardless_subscribe(subscription_id: 'SB3')
    end

    assert_nil @organisation.reload.gocardless_sync_error
    assert_nil donor.call('unnamed@example.com').monthly_donation_method
    assert_nil donor.call('webhook@example.com').monthly_donation_method
    assert_equal ['GoCardless', 10.0, true], donation.call('annual@example.com')
  end

  test 'a rejected GoCardless access token is reported and leaves donors as they were, until a new token is saved' do
    covers 'organisations/gocardless-token-rejected@62b4d9'
    create_organisation(currency: 'GBP', gocardless_access_token: 'token', gocardless_subscriptions: true)
    donor = @organisation.organisationships.create!(account: FactoryBot.create(:account), monthly_donation_method: 'GoCardless',
                                                    monthly_donation_amount: 5, monthly_donation_currency: 'GBP', sent_monthly_donation_welcome: true)
    subscriptions_service = Object.new
    subscriptions_service.define_singleton_method(:list) do |params:| # rubocop:disable Lint/UnusedBlockArgument -- the client's own signature
      raise GoCardlessPro::AuthenticationError, { 'message' => 'Access token not active', 'errors' => [] }
    end
    client = api_object(subscriptions: subscriptions_service)

    GoCardlessPro::Client.stub(:new, client) { @organisation.sync_with_gocardless }

    assert_equal ['GoCardless', 5.0, 'GBP'], [donor.reload.monthly_donation_method, donor.monthly_donation_amount, donor.monthly_donation_currency]
    assert_includes @organisation.reload.gocardless_sync_error, 'access token'

    sign_in(@account)
    visit "/o/#{@organisation.slug}/edit"
    click_link 'Payments'
    within('#payment-gocardless') do
      assert page.has_content? 'The last GoCardless sync failed: GoCardless rejected the access token'
      fill_in 'GoCardless access token', with: 'new-token'
    end
    click_button 'Update organisation'
    assert page.has_content? 'The organisation was saved'
    assert_equal 'new-token', @organisation.reload.gocardless_access_token
    assert_nil @organisation.gocardless_sync_error
    visit "/o/#{@organisation.slug}/edit"
    click_link 'Payments'
    assert page.has_css? '#payment-gocardless'
    assert page.has_no_content? 'The last GoCardless sync failed'

    # A sync that works clears it too
    @organisation.set(gocardless_sync_error: 'GoCardless rejected the access token: paste a new one')
    GoCardlessPro::Client.stub(:new, gocardless_client([])) { @organisation.sync_with_gocardless }
    assert_nil @organisation.reload.gocardless_sync_error
  end

  test 'a GoCardless sync that fails partway leaves every donor and the total as they were' do
    covers 'organisations/gocardless-sync-failed-partway@93073a'
    create_organisation(currency: 'GBP', gocardless_access_token: 'token', gocardless_subscriptions: true)
    donors = [1, 2].map do |i|
      @organisation.organisationships.create!(account: FactoryBot.create(:account, email: "donor#{i}@example.com"), monthly_donation_method: 'GoCardless',
                                              monthly_donation_amount: 10, monthly_donation_currency: 'GBP', monthly_donation_start_date: Date.new(2026, 1, 1),
                                              sent_monthly_donation_welcome: true)
    end
    @organisation.set_counts
    total = @organisation.monthly_donations_count
    assert_equal '£20', total
    donor_details = -> { donors.map { |donor| donor.reload.attributes.slice(*%w[monthly_donation_method monthly_donation_amount monthly_donation_currency monthly_donation_start_date monthly_donation_annual]) } }
    before = donor_details.call
    # Both now give £15, so a donor updated before the failure would show
    subscriptions = [1, 2].map do |i|
      [gocardless_subscription(i, amount: 1500, currency: 'GBP'), api_object(given_name: 'Donor', family_name: i.to_s, email: "donor#{i}@example.com", postal_code: nil)]
    end

    # The first donor's mandate times out, or the second donor's customer is refused after the first was read
    { mandates: ['MD1', Faraday::TimeoutError.new, 'timeout'],
      customers: ['MD2', GoCardlessPro::AuthenticationError.new({ 'message' => 'Access token not active', 'errors' => [] }), 'access token'] }.each do |service, (failing_id, error, message)|
      client = gocardless_client(subscriptions)
      lookup = client.public_send(service)
      get = lookup.method(:get)
      lookup.define_singleton_method(:get) { |id| id == failing_id ? raise(error) : get.call(id) }

      GoCardlessPro::Client.stub(:new, client) { @organisation.sync_with_gocardless }
      Organisation.set_counts

      assert_equal before, donor_details.call, service
      assert_equal total, @organisation.reload.monthly_donations_count, service
      assert_equal 2, @organisation.monthly_donors_count, service
      assert_includes @organisation.gocardless_sync_error, message, service
    end

    # Once GoCardless answers, the sync goes through and clears the error
    GoCardlessPro::Client.stub(:new, gocardless_client(subscriptions)) { @organisation.sync_with_gocardless }
    Organisation.set_counts
    assert_equal [15.0, 15.0], (donors.map { |donor| donor.reload.monthly_donation_amount })
    assert_nil @organisation.reload.gocardless_sync_error
    refute_equal total, @organisation.monthly_donations_count
  end

  test 'a GoCardless or Patreon sync that stops while recording donors leaves those it had not reached as they were' do
    covers 'organisations/monthly-donors-sync-stopped@83767e'
    create_organisation(currency: 'GBP', gocardless_access_token: 'token', gocardless_subscriptions: true,
                        patreon_client_id: 'client', patreon_client_secret: 'secret', patreon_refresh_token: 'refresh')
    syncs = {
      'GoCardless' => lambda do
        subscriptions = [1, 2].map do |i|
          [gocardless_subscription(i, amount: 1500, currency: 'GBP'), api_object(given_name: 'Donor', family_name: i.to_s, email: "gocardless#{i}@example.com", postal_code: nil)]
        end
        GoCardlessPro::Client.stub(:new, gocardless_client(subscriptions)) { @organisation.sync_with_gocardless }
      end,
      'Patreon' => lambda do
        members = [1, 2].map do |i|
          [{ email: "patreon#{i}@example.com", full_name: "Patron #{i}", patron_status: 'active_patron', pledge_cadence: 1, currently_entitled_amount_cents: 1500 }, []]
        end
        @organisation.stub(:patreon_connection, patreon_connection(members: members)) { @organisation.sync_with_patreon }
      end
    }

    syncs.each do |method, sync|
      donors = [1, 2].map do |i|
        @organisation.organisationships.create!(account: FactoryBot.create(:account, email: "#{method.downcase}#{i}@example.com"), monthly_donation_method: method,
                                                monthly_donation_amount: 10, monthly_donation_currency: 'GBP', sent_monthly_donation_welcome: true)
      end
      # Writing the second donor fails, as when the database stops answering
      record = @organisation.method(:record_monthly_donor)
      failing = lambda do |**donation|
        raise Mongo::Error::SocketError, 'connection lost' if donation[:email] == "#{method.downcase}2@example.com"

        record.call(**donation)
      end

      @organisation.stub(:record_monthly_donor, failing) { assert_raises(Mongo::Error::SocketError) { sync.call } }

      assert_equal [[method, 15.0], [method, 10.0]], (donors.map { |donor| [donor.reload.monthly_donation_method, donor.monthly_donation_amount] }), method
      sync.call
      assert_equal [15.0, 15.0], (donors.map { |donor| donor.reload.monthly_donation_amount }), method
    end
    Organisation.set_counts
    assert_equal 4, @organisation.reload.monthly_donors_count
  end

  test 'admins add a follower by email, making an account for an email that has none, and are told if they already follow' do
    covers_route 'POST /o/:slug/add_follower'
    create_organisation
    sign_in(@account)
    visit "/o/#{@organisation.slug}/followers"
    click_link 'Add a follower'
    fill_in 'Email', with: 'new.follower@example.com'
    click_button 'Add follower'
    assert page.has_content? 'new.follower'
    follower = Account.find_by(email: 'new.follower@example.com')
    assert_equal 'new.follower', follower.name
    assert @organisation.organisationships.find_by(account: follower)

    click_link 'Add a follower'
    fill_in 'Email', with: ' New.Follower@example.com '
    click_button 'Add follower'
    assert page.has_content? 'That person is already following the organisation'
    assert_equal 1, Account.and(email: 'new.follower@example.com').count
  end

  test "someone who doesn't follow can't be made an admin, which would make them a follower and show their email" do
    covers 'organisations/only-followers-made-admins@7eda4a'
    covers_route 'POST /o/:slug/organisationships/admin'
    create_organisation
    stranger = FactoryBot.create(:account, email: 'stranger@example.com', email_privacy: 'Only me')
    sign_in_with_rack(@account)
    post "/o/#{@organisation.slug}/organisationships/admin", organisationship: { account_id: stranger.id }
    assert_equal 422, last_response.status
    assert_nil @organisation.organisationships.find_by(account: stranger)
    get "/o/#{@organisation.slug}/followers"
    assert last_response.ok?
    refute_includes last_response.body, stranger.email

    @organisation.organisationships.create!(account: stranger)
    post "/o/#{@organisation.slug}/organisationships/admin", organisationship: { account_id: stranger.id }
    assert last_response.redirect?
    assert @organisation.organisationships.find_by(account: stranger).admin?
    get "/o/#{@organisation.slug}/followers"
    assert_includes last_response.body, stranger.email
  end

  test "an admin choosing someone who doesn't follow as an admin is told to add them as a follower first, then can" do
    covers 'organisations/only-followers-made-admins@7eda4a'
    covers_route 'POST /o/:slug/organisationships/admin'
    create_organisation
    colleague = FactoryBot.create(:account, name: 'Cole League', email: 'colleague@example.com', has_signed_in: true)
    admins_box = "[data-pagelet-url='/o/#{@organisation.slug}/organisationships/admins']"
    choose_as_admin = lambda do
      visit "/o/#{@organisation.slug}"
      within(admins_box) { find('.add-role-toggle').click }
      choose_in_lookup('organisationship_account_id', colleague.name)
      within(admins_box) { click_button 'Add admin' }
    end

    sign_in(@account)
    choose_as_admin.call
    assert page.has_css? "#{admins_box} .pagelet-form-error", text: 'Only followers can be made admins. Add this person as a follower first.'
    assert_nil @organisation.organisationships.find_by(account: colleague)

    visit "/o/#{@organisation.slug}/followers"
    click_link 'Add a follower'
    fill_in 'Email', with: colleague.email
    click_button 'Add follower'
    assert page.has_content? colleague.name
    choose_as_admin.call
    assert page.has_css? "#{admins_box} img[alt='#{colleague.name}']"
    assert @organisation.organisationships.find_by(account: colleague).admin?
  end
end
