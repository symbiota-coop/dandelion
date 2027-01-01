require_relative '../test_config'
require_relative '../helpers/checkout_webhook_helpers'
require_relative '../helpers/stripe_connect_helpers'

# Stripe Connect: the webhook for checkouts on connected accounts, connecting an organisation's (or a person's) Stripe
# account by OAuth, and disconnecting it
class PaymentsStripeConnectTest < ActiveSupport::TestCase
  include Rack::Test::Methods
  include CheckoutWebhookHelpers
  include StripeConnectHelpers

  CONNECT_SECRET = 'whsec_connect_test'.freeze

  # Webhook

  # Posts payload to the Connect webhook as Stripe would, signed with secret
  def deliver_connect_webhook(payload, secret: CONNECT_SECRET)
    deliver_stripe_webhook('/organisations/stripe_connect_webhook', payload, secret: secret, env: { 'STRIPE_ENDPOINT_SECRET_CONNECT' => CONNECT_SECRET })
  end

  def create_connect_order
    create_organisation(stripe_pk: nil, stripe_sk: nil, stripe_connect_json: { 'stripe_user_id' => 'acct_connect' }.to_json)
    create_event(prices: [10])
    create_incomplete_order(@event, value: 10, session_id: "cs_#{SecureRandom.hex(4)}")
  end

  test 'a paid checkout on a connected account completes its order and sends the tickets once' do
    order = create_connect_order

    deliver_connect_webhook(checkout_completed_payload(order.session_id))

    assert_equal 200, last_response.status
    assert order.reload.payment_completed?
    assert order.tickets.first.payment_completed?
    assert_equal 1, send_tickets_jobs(order, by: :session_id).count
  end

  test 'a checkout that is not yet paid waits for its async payment to succeed' do
    order = create_connect_order

    deliver_connect_webhook(checkout_completed_payload(order.session_id, payment_status: 'unpaid'))
    assert_equal 200, last_response.status
    refute order.reload.payment_completed?
    assert_equal 0, send_tickets_jobs(order, by: :session_id).count

    deliver_connect_webhook(checkout_completed_payload(order.session_id, type: 'checkout.session.async_payment_succeeded'))
    assert order.reload.payment_completed?
    assert_equal 1, send_tickets_jobs(order, by: :session_id).count
  end

  test 'a paid checkout restores and completes its order once it was deleted' do
    order = create_connect_order
    order.destroy
    assert_nil Order.find(order.id)

    deliver_connect_webhook(checkout_completed_payload(order.session_id))

    assert_equal 200, last_response.status
    restored = Order.find(order.id)
    assert restored
    assert restored.payment_completed?
    assert restored.restored?
    assert_equal 1, restored.tickets.count
    assert restored.tickets.first.payment_completed?
    assert_equal 1, send_tickets_jobs(order, by: :session_id).count
  end

  test 'the same webhook delivered again does not complete the order twice' do
    order = create_connect_order
    payload = checkout_completed_payload(order.session_id)

    deliver_connect_webhook(payload)
    completed_at = order.reload.completed_at
    deliver_connect_webhook(payload)

    assert_equal 200, last_response.status
    assert_equal completed_at, order.reload.completed_at
    assert_equal 1, order.tickets.count
    assert_equal 1, send_tickets_jobs(order, by: :session_id).count
  end

  test 'two deliveries of a paid checkout at once complete the order and send the tickets once' do
    order = create_connect_order

    statuses = deliver_twice_writing_at_once('/organisations/stripe_connect_webhook', 'STRIPE_ENDPOINT_SECRET_CONNECT', CONNECT_SECRET,
                                             checkout_completed_payload(order.session_id), collection: 'orders')

    assert_equal [200, 200], statuses
    assert order.reload.payment_completed?
    assert_equal 1, send_tickets_jobs(order, by: :session_id).count
  end

  test 'an order already completed is left as it was' do
    order = create_connect_order
    order.payment_completed!
    completed_at = order.reload.completed_at

    deliver_connect_webhook(checkout_completed_payload(order.session_id))

    assert_equal 200, last_response.status
    assert_equal completed_at, order.reload.completed_at
    assert_equal 0, send_tickets_jobs(order, by: :session_id).count
  end

  test 'a paid checkout with an unknown session id changes nothing' do
    covers_route 'POST /organisations/stripe_connect_webhook'
    order = create_connect_order

    deliver_connect_webhook(checkout_completed_payload('cs_unknown'))

    assert_equal 200, last_response.status
    refute order.reload.payment_completed?
    assert_equal 0, send_tickets_jobs(order, by: :session_id).count
  end

  test 'a webhook with a bad signature is refused and completes nothing' do
    order = create_connect_order

    deliver_connect_webhook(checkout_completed_payload(order.session_id), secret: 'whsec_wrong')
    assert_equal 200, last_response.status

    refute order.reload.payment_completed?
    assert_equal 0, send_tickets_jobs(order, by: :session_id).count
  end

  # Disconnecting

  def connect_json
    { 'stripe_user_id' => 'acct_connected' }.to_json
  end

  test 'an organisation admin disconnects the organisation from Stripe, forgetting its account' do
    covers_route 'POST /organisations/stripe_disconnect'
    create_organisation(stripe_connect_json: connect_json)
    @organisation.set(stripe_account_json: { 'id' => 'acct_connect' }.to_json)
    sign_in_with_rack(@account)

    post '/organisations/stripe_disconnect', organisation_id: @organisation.id

    assert_equal 302, last_response.status
    assert_equal "/o/#{@organisation.slug}/edit", URI(last_response.location).path
    assert_nil @organisation.reload.stripe_connect_json
    assert_nil @organisation.stripe_account_json
  end

  test 'someone who is not an admin of the organisation cannot disconnect it from Stripe' do
    create_organisation(stripe_connect_json: connect_json)
    member = FactoryBot.create(:account)
    @organisation.organisationships.create!(account: member)
    sign_in_with_rack(member)

    post '/organisations/stripe_disconnect', organisation_id: @organisation.id

    assert_equal 302, last_response.status
    assert_equal "/o/#{@organisation.slug}", URI(last_response.location).path
    assert_equal connect_json, @organisation.reload.stripe_connect_json
  end

  test 'disconnecting an organisation that does not exist is not found' do
    create_organisation
    sign_in_with_rack(@account)

    post '/organisations/stripe_disconnect', organisation_id: BSON::ObjectId.new.to_s

    assert_equal 404, last_response.status
  end

  test 'a member disconnects their own Stripe account from an organisation and no one else\'s' do
    create_organisation
    member = FactoryBot.create(:account)
    own = @organisation.organisationships.create!(account: member, stripe_connect_json: connect_json,
                                                  stripe_account_json: { 'id' => 'acct_member' }.to_json)
    admins = @organisation.organisationships.find_by(account: @account)
    admins.set(stripe_connect_json: connect_json)
    sign_in_with_rack(member)

    post "/o/#{@organisation.slug}/stripe_disconnect"

    assert_equal 302, last_response.status
    assert_equal "/o/#{@organisation.slug}", URI(last_response.location).path
    assert_nil own.reload.stripe_connect_json
    assert_nil own.stripe_account_json
    assert_equal connect_json, admins.reload.stripe_connect_json
  end

  test 'someone with no organisationship has nothing to disconnect' do
    create_organisation
    @organisation.organisationships.find_by(account: @account).set(stripe_connect_json: connect_json)
    sign_in_with_rack(FactoryBot.create(:account))

    post "/o/#{@organisation.slug}/stripe_disconnect"

    assert_equal 404, last_response.status
    assert_equal connect_json, @organisation.organisationships.find_by(account: @account).stripe_connect_json
  end

  test 'disconnecting a personal Stripe account needs signing in' do
    covers_route 'POST /o/:slug/stripe_disconnect'
    create_organisation
    @organisation.organisationships.find_by(account: @account).set(stripe_connect_json: connect_json)

    post "/o/#{@organisation.slug}/stripe_disconnect"

    assert_equal 302, last_response.status
    assert_equal connect_json, @organisation.organisationships.find_by(account: @account).stripe_connect_json
  end

  # Connecting (the OAuth callback). An organisation admin's own state connecting the organisation, and another account's
  # state being refused, are tested in organisations/payments_test.rb, and the page that posts here in
  # stripe_connecting_test.rb

  # Posts code as the connecting page does for the organisation's admin, and follows it back to the settings
  def connect_organisation(code)
    post '/organisations/stripe_connect', state: oauth_state(@organisation, @account), code: code
    follow_redirect!
  end

  test 'a personal connection\'s state cannot connect the organisation' do
    create_organisation
    sign_in_with_rack(@account)

    codes = stub_stripe_oauth { post '/organisations/stripe_connect', state: oauth_state(@organisation, @account, personal: true), code: 'ac_code' }

    assert_equal '/', URI(last_response.location).path
    assert_empty codes
    assert_nil @organisation.reload.stripe_connect_json
  end

  test 'a valid state for someone who is not an admin does not connect the organisation' do
    create_organisation
    member = FactoryBot.create(:account)
    @organisation.organisationships.create!(account: member)
    sign_in_with_rack(member)

    codes = stub_stripe_oauth { post '/organisations/stripe_connect', state: oauth_state(@organisation, member), code: 'ac_code' }

    assert_equal "/o/#{@organisation.slug}", URI(last_response.location).path
    assert_empty codes
    assert_nil @organisation.reload.stripe_connect_json
  end

  test 'a connection cancelled on Stripe changes nothing' do
    create_organisation
    sign_in_with_rack(@account)

    codes = stub_stripe_oauth do
      get '/organisations/stripe_connect', state: oauth_state(@organisation, @account), error: 'access_denied', error_description: 'The user denied your request'
    end

    assert_equal "/o/#{@organisation.slug}/edit", URI(last_response.location).path
    assert_empty codes
    assert_nil @organisation.reload.stripe_connect_json
  end

  test 'a member connects their own Stripe account to an organisation, not the organisation\'s' do
    covers_route 'POST /o/:slug/stripe_connect'
    create_organisation
    member = FactoryBot.create(:account)
    sign_in_with_rack(member)
    token_json = { 'stripe_user_id' => 'acct_member', 'access_token' => 'sk_member' }.to_json

    codes = stub_stripe_oauth(token_json: token_json, account_attributes: { 'id' => 'acct_member' }) do
      post "/o/#{@organisation.slug}/stripe_connect", state: oauth_state(@organisation, member, personal: true), code: 'ac_code'
    end

    assert_equal "/o/#{@organisation.slug}", URI(last_response.location).path
    assert_equal ['ac_code'], codes
    organisationship = member.organisationships.find_by(organisation: @organisation)
    assert_equal token_json, organisationship.stripe_connect_json
    assert_equal({ 'id' => 'acct_member' }, JSON.parse(organisationship.stripe_account_json))
    assert_nil @organisation.reload.stripe_connect_json
  end

  test 'a personal connection whose state names another organisation fails the security check' do
    create_organisation
    other_organisation = FactoryBot.create(:organisation, account: FactoryBot.create(:account))
    member = FactoryBot.create(:account)
    sign_in_with_rack(member)

    codes = stub_stripe_oauth do
      post "/o/#{@organisation.slug}/stripe_connect", state: oauth_state(other_organisation, member, personal: true), code: 'ac_code'
    end

    assert_equal "/o/#{@organisation.slug}", URI(last_response.location).path
    assert_empty codes
    assert_nil member.organisationships.find_by(organisation: @organisation)
    assert_nil member.organisationships.find_by(organisation: other_organisation)
  end

  test 'an organisation\'s state cannot connect a personal Stripe account' do
    create_organisation
    sign_in_with_rack(@account)

    codes = stub_stripe_oauth { post "/o/#{@organisation.slug}/stripe_connect", state: oauth_state(@organisation, @account), code: 'ac_code' }

    assert_equal "/o/#{@organisation.slug}", URI(last_response.location).path
    assert_empty codes
    assert_nil @organisation.organisationships.find_by(account: @account).stripe_connect_json
  end

  # The page submits itself, too soon for a browser test to read it (see stripe_connecting_test.rb)
  test 'coming back from Stripe shows at once that it is connecting, before Stripe is asked anything' do
    create_organisation(stripe_pk: nil, stripe_sk: nil)
    member = FactoryBot.create(:account)

    { @account => ['/organisations/stripe_connect', false], member => ["/o/#{@organisation.slug}/stripe_connect", true] }.each do |account, (path, personal)|
      sign_in_with_rack(account)
      codes = stub_stripe_oauth { get path, state: oauth_state(@organisation, account, personal: personal), code: 'ac_code' }

      assert_equal 200, last_response.status
      assert_includes last_response.body, 'Connecting to Stripe…'
      assert_empty codes
    end
    assert_nil @organisation.reload.stripe_connect_json
    assert_nil member.organisationships.find_by(organisation: @organisation)
  end

  test 'an organisation\'s code used again says it is connected without going back to Stripe, and a spent one that it was used' do
    create_organisation(stripe_pk: nil, stripe_sk: nil)
    sign_in_with_rack(@account)

    codes = stub_stripe_oauth(spent: ['ac_spent']) do
      connect_organisation('ac_spent')
      assert_includes last_response.body, 'has already been used or has expired'
      assert_nil @organisation.reload.stripe_connect_json

      connect_organisation('ac_code')
      assert_includes last_response.body, 'Connected!'
      connected = @organisation.reload.stripe_connect_json
      assert connected

      connect_organisation('ac_code')
      assert_includes last_response.body, 'Connected!'
      refute_includes last_response.body, 'has already been used or has expired'
      assert_equal connected, @organisation.reload.stripe_connect_json
    end
    assert_equal %w[ac_spent ac_code], codes
  end

  test 'a member\'s code used again says they are connected without going back to Stripe, and a spent one that it was used' do
    create_organisation
    member = FactoryBot.create(:account)
    sign_in_with_rack(member)
    callback = ->(code) { post "/o/#{@organisation.slug}/stripe_connect", state: oauth_state(@organisation, member, personal: true), code: code }

    codes = stub_stripe_oauth(spent: ['ac_spent']) do
      callback.call('ac_spent')
      follow_redirect!
      assert_includes last_response.body, 'has already been used or has expired'

      2.times do
        callback.call('ac_code')
        follow_redirect!
        assert_includes last_response.body, "Connected to #{@organisation.name}!"
        refute_includes last_response.body, 'has already been used or has expired'
      end
    end
    assert_equal %w[ac_spent ac_code], codes
  end

  test 'the page loaded again while Stripe is still answering waits, rather than sending the code again or saying the link was used' do
    create_organisation(stripe_pk: nil, stripe_sk: nil)
    member = FactoryBot.create(:account)
    organisationship = @organisation.organisationships.create!(account: member)

    { 'ac_organisation' => @organisation, 'ac_member' => organisationship }.each do |code, record|
      helpers = Dandelion::App.new!
      connect = -> { helpers.connect_stripe_account(record.class.find(record.id), api_key: 'sk_test', code: code) }
      second = nil
      # Time for the second to trade the code too, if nothing holds it back
      start_second = lambda do
        second = Thread.new { connect.call }
        sleep 0.5
      end
      codes = stub_stripe_oauth(on_trade: start_second) do
        assert_equal :connected, connect.call
        assert_equal :already_connected, second.value
      end
      assert_equal [code], codes
    end
  end

  test 'a code whose first try failed is not sent again, and a fresh one connects the organisation' do
    create_organisation(stripe_pk: nil, stripe_sk: nil)
    sign_in_with_rack(@account)
    tries = 0
    time_out_once = -> { raise Faraday::TimeoutError if (tries += 1) == 1 }

    codes = stub_stripe_oauth(on_trade: time_out_once) do
      connect_organisation('ac_code')
      assert_includes last_response.body, 'There was an error connecting your organisation'

      connect_organisation('ac_code')
      assert_includes last_response.body, 'has already been used or has expired'
      refute_includes last_response.body, 'Connected!'
      assert_nil @organisation.reload.stripe_connect_json

      connect_organisation('ac_fresh')
      assert_includes last_response.body, 'Connected!'
    end
    assert_equal %w[ac_code ac_fresh], codes
    assert_equal 'acct_new', @organisation.reload.stripe_user_id
  end

  test 'a code used again after disconnecting asks for a new connection, which a fresh one makes' do
    create_organisation(stripe_pk: nil, stripe_sk: nil)
    sign_in_with_rack(@account)

    codes = stub_stripe_oauth do
      connect_organisation('ac_code')
      assert_equal 'acct_new', @organisation.reload.stripe_user_id
      post '/organisations/stripe_disconnect', organisation_id: @organisation.id
      assert_nil @organisation.reload.stripe_connect_json

      connect_organisation('ac_code')
      assert_includes last_response.body, 'has already been used or has expired'
      assert_nil @organisation.reload.stripe_connect_json

      connect_organisation('ac_fresh')
      assert_includes last_response.body, 'Connected!'
    end
    assert_equal %w[ac_code ac_fresh], codes
    assert_equal 'acct_new', @organisation.reload.stripe_user_id
  end

  test 'a Connect link still works the best part of a day later, after setting up a Stripe account, but not after that' do
    create_organisation(stripe_pk: nil, stripe_sk: nil)
    state = oauth_state(@organisation, @account)

    travel 25.hours do
      sign_in_with_rack(@account)
      codes = stub_stripe_oauth { post '/organisations/stripe_connect', state: state, code: 'ac_code' }
      assert_empty codes
      assert_nil @organisation.reload.stripe_connect_json
    end
    travel 23.hours do
      sign_in_with_rack(@account)
      stub_stripe_oauth { post '/organisations/stripe_connect', state: state, code: 'ac_code' }
      assert_equal 'acct_new', @organisation.reload.stripe_user_id
    end
  end
end
