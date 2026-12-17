require_relative '../test_config'
require_relative '../helpers/checkout_webhook_helpers'
require_relative '../helpers/bookings_helpers'
require_relative '../helpers/orders_helpers'

# Two Stripe Connect platforms at once (StripePlatform): organisations connected before the move stay on the legacy
# platform, with its keys, until they reconnect to the current one, which new connections and Dandelion's own sales use;
# and once the legacy platform closes, organisations still on it count as not connected
class PaymentsStripePlatformsTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include CheckoutWebhookHelpers
  include BookingsHelpers
  include OrdersHelpers

  CURRENT_SECRET = 'whsec_current'.freeze
  LEGACY_SECRET = 'whsec_legacy'.freeze
  TWO_PLATFORMS = {
    'STRIPE_SK' => 'sk_test_current', 'STRIPE_PK' => 'pk_test_current', 'STRIPE_CLIENT_ID' => 'ca_current',
    'STRIPE_ENDPOINT_SECRET_CONNECT' => CURRENT_SECRET,
    'STRIPE_LEGACY_SK' => 'sk_test_legacy', 'STRIPE_LEGACY_PK' => 'pk_test_legacy', 'STRIPE_LEGACY_ENDPOINT_SECRET_CONNECT' => LEGACY_SECRET,
    'STRIPE_LEGACY_CLOSED' => nil
  }.freeze
  LEGACY_CLOSED = TWO_PLATFORMS.merge('STRIPE_LEGACY_CLOSED' => '1').freeze
  ONE_PLATFORM = TWO_PLATFORMS.transform_values { nil }.merge(
    'STRIPE_SK' => 'sk_test_only', 'STRIPE_PK' => 'pk_test_only', 'STRIPE_CLIENT_ID' => 'ca_only', 'STRIPE_ENDPOINT_SECRET_CONNECT' => CURRENT_SECRET
  ).freeze

  # A new organisation, with a new admin, connected to platform
  def connect_organisation(platform, stripe_user_id: 'acct_connect')
    @account = FactoryBot.create(:account)
    create_organisation(stripe_pk: nil, stripe_sk: nil)
    @organisation.set(stripe_connect_json: { 'stripe_user_id' => stripe_user_id }.to_json, stripe_platform: platform)
  end

  # The Connect webhook

  def deliver_checkout_webhook_to_connect(order, secret:, env:)
    deliver_stripe_webhook('/organisations/stripe_connect_webhook', checkout_completed_payload(order.session_id), secret: secret, env: env)
  end

  test 'the Connect webhook completes checkouts signed by either platform, and only the current one once the legacy platform closes' do
    connect_organisation(nil)
    create_event(prices: [10])
    on_legacy, on_current, after_closing, forged = Array.new(4) { create_incomplete_order(@event, value: 10, session_id: "cs_#{SecureRandom.hex(4)}") }

    deliver_checkout_webhook_to_connect(on_legacy, secret: LEGACY_SECRET, env: TWO_PLATFORMS)
    deliver_checkout_webhook_to_connect(on_current, secret: CURRENT_SECRET, env: TWO_PLATFORMS)
    deliver_checkout_webhook_to_connect(forged, secret: 'whsec_other', env: TWO_PLATFORMS)
    deliver_checkout_webhook_to_connect(after_closing, secret: LEGACY_SECRET, env: LEGACY_CLOSED)

    assert_equal 200, last_response.status
    assert on_legacy.reload.payment_completed?
    assert on_current.reload.payment_completed?
    refute forged.reload.payment_completed?
    refute after_closing.reload.payment_completed?
    assert_equal 1, send_tickets_jobs(on_legacy, by: :session_id).count

    # The current platform's still complete once the legacy one has closed
    deliver_checkout_webhook_to_connect(after_closing, secret: CURRENT_SECRET, env: LEGACY_CLOSED)
    assert after_closing.reload.payment_completed?
  end

  test 'with one platform, the Connect webhook takes its secret alone, as before' do
    connect_organisation(nil)
    create_event(prices: [10])
    signed, legacy_signed = Array.new(2) { create_incomplete_order(@event, value: 10, session_id: "cs_#{SecureRandom.hex(4)}") }

    deliver_checkout_webhook_to_connect(signed, secret: CURRENT_SECRET, env: ONE_PLATFORM)
    deliver_checkout_webhook_to_connect(legacy_signed, secret: LEGACY_SECRET, env: ONE_PLATFORM)

    assert signed.reload.payment_completed?
    refute legacy_signed.reload.payment_completed?
  end

  # Connecting

  def organisation_oauth_state
    TokenVerifier.generate("stripe_connect_org:#{@organisation.id}:#{@account.id}", expires_in: STRIPE_CONNECT_OAUTH_STATE_EXPIRES_IN, purpose: STRIPE_CONNECT_OAUTH_STATE_PURPOSE)
  end

  # Connects @organisation by OAuth with Stripe's token endpoint and account lookup faked; returns the client secret the
  # code was traded with and the key the account was looked up with
  def connect_by_oauth
    keys = {}
    connection = Object.new
    connection.define_singleton_method(:post) do |_url, params|
      keys[:client_secret] = params[:client_secret]
      Struct.new(:success?, :body).new(true, { 'stripe_user_id' => 'acct_own' }.to_json)
    end
    Faraday.stub(:new, ->(*) { connection }) do
      Stripe::Account.stub(:retrieve, lambda { |id, opts|
        keys[:account_lookup] = opts[:api_key]
        { 'id' => id }
      }) do
        get '/organisations/stripe_connect', code: 'ac_code', state: organisation_oauth_state
      end
    end
    keys
  end

  test 'a new connection goes to the current platform once there are two, and to the only one, as the legacy one, before' do
    create_organisation(stripe_pk: nil, stripe_sk: nil)
    sign_in_with_rack(@account)

    keys = with_env(ONE_PLATFORM) { connect_by_oauth }
    assert_equal({ client_secret: 'sk_test_only', account_lookup: 'sk_test_only' }, keys)
    assert_equal 'acct_own', @organisation.reload.stripe_user_id
    assert_equal StripePlatform::LEGACY, @organisation.stripe_platform

    # Reconnecting, once there are two
    keys = with_env(TWO_PLATFORMS) { connect_by_oauth }
    assert_equal({ client_secret: 'sk_test_current', account_lookup: 'sk_test_current' }, keys)
    assert_equal 'acct_own', @organisation.reload.stripe_user_id
    assert_equal StripePlatform::CURRENT, @organisation.stripe_platform

    post '/organisations/stripe_disconnect', organisation_id: @organisation.id
    assert_nil @organisation.reload.stripe_connect_json
    assert_nil @organisation.stripe_platform
  end

  # Paying

  # Stripe.js, as the event page calls it: records the key and account it was given and the session it was sent to
  def record_stripe_js
    execute_script <<~JS
      window.Stripe = function (pk, options) {
        return { redirectToCheckout: function (o) {
          document.body.dataset.stripePk = pk
          document.body.dataset.stripeAccount = (options || {}).stripeAccount
          document.body.dataset.checkoutSession = o.sessionId
        } }
      }
    JS
  end

  # Buys a £10 ticket to @event by card, as a new account; returns the options the checkout session was created with
  def buy_by_card
    sign_in(FactoryBot.create(:account))
    visit "/e/#{@event.slug}"
    record_stripe_js
    select 1, from: "quantities[#{@event.ticket_types.first.id}]"
    opts = nil
    session_id = "cs_#{SecureRandom.hex(4)}"
    Stripe::Checkout::Session.stub(:create, lambda { |_params, session_opts|
      opts = session_opts
      api_object(id: session_id, payment_intent: "pi_#{SecureRandom.hex(4)}", url: 'https://checkout.stripe.com/test')
    }) do
      click_button 'Pay £10.00'
      assert has_checkout_session?(session_id)
    end
    opts
  end

  test "a ticket bought from an organisation on the legacy platform is paid on it, and one on the current platform on that" do
    with_env(TWO_PLATFORMS) do
      { nil => %w[sk_test_legacy pk_test_legacy legacy], StripePlatform::CURRENT => %w[sk_test_current pk_test_current current] }.each do |platform, (sk, pk, recorded)|
        connect_organisation(platform)
        create_event(prices: [10])

        opts = buy_by_card

        assert_equal [sk, 'acct_connect'], opts.values_at(:api_key, :stripe_account)
        assert page.has_css?("body[data-stripe-pk='#{pk}'][data-stripe-account='acct_connect']")
        assert_equal recorded, @event.orders.last.stripe_platform
      end
    end
  end

  test 'with one platform, a connected organisation is paid with its keys, as before' do
    with_env(ONE_PLATFORM) do
      connect_organisation(nil)
      create_event(prices: [10])

      opts = buy_by_card

      assert_equal %w[sk_test_only acct_connect], opts.values_at(:api_key, :stripe_account)
      assert page.has_css?("body[data-stripe-pk='pk_test_only']")
    end
  end

  test 'once the legacy platform closes, an organisation still on it counts as not connected, and one that reconnected still is' do
    connect_organisation(nil)
    with_env(TWO_PLATFORMS) do
      assert @organisation.stripe_connected?
      assert @organisation.payment_method?
    end
    with_env(LEGACY_CLOSED) do
      refute @organisation.stripe_connected?
      refute @organisation.payment_method?
      refute @organisation.stripe_connect?

      @organisation.set(stripe_platform: StripePlatform::CURRENT)
      assert @organisation.stripe_connected?
      assert @organisation.payment_method?
    end
  end

  # Refunding

  # Refunds order by Stripe as destroying it does; returns the options the payment intent was retrieved with and the
  # refund's params and options
  def refund_by_stripe(order)
    calls = {}
    Stripe::PaymentIntent.stub(:retrieve, lambda { |_id, opts|
      calls[:retrieve] = opts
      stripe_payment_intent('ch_test')
    }) do
      Stripe::Refund.stub(:create, lambda { |params, opts|
        calls[:refund] = [params, opts]
      }) do
        EventPaymentMethod::Stripe.refund(order, on_error: ->(error) { flunk error.message }, refund_application_fee: true)
      end
    end
    calls
  end

  test 'an order is refunded on the platform it was paid on, after its organisation reconnects, and on the current one once the legacy one closes' do
    connect_organisation(StripePlatform::CURRENT)
    create_event(prices: [10])
    # From before there were two platforms, so on the legacy one
    order = create_paid_order(@event)
    assert_nil order.stripe_platform

    calls = with_env(TWO_PLATFORMS) { refund_by_stripe(order) }
    assert_equal %w[sk_test_legacy acct_connect], calls[:retrieve].values_at(:api_key, :stripe_account)
    params, opts = calls[:refund]
    assert_equal true, params[:refund_application_fee]
    assert_equal %w[sk_test_legacy acct_connect], opts.values_at(:api_key, :stripe_account)

    # The legacy platform's application fee can't be refunded from the current one
    calls = with_env(LEGACY_CLOSED) { refund_by_stripe(order) }
    params, opts = calls[:refund]
    assert_nil params[:refund_application_fee]
    assert_equal %w[sk_test_current acct_connect], opts.values_at(:api_key, :stripe_account)

    current_order = create_paid_order(@event)
    current_order.set(stripe_platform: StripePlatform::CURRENT)
    params, opts = with_env(LEGACY_CLOSED) { refund_by_stripe(current_order) }[:refund]
    assert_equal true, params[:refund_application_fee]
    assert_equal 'sk_test_current', opts[:api_key]
  end

  # Dandelion's monthly contributions

  # Each platform's charges and application fees, by its key: £100 and £10 on the current one, £50 and £5 on the
  # legacy one, with no Stripe fees
  def with_stripe_lists(&)
    charges = { 'sk_test_current' => 10_000, 'sk_test_legacy' => 5000, 'sk_test_only' => 10_000 }
    fees = { 'sk_test_current' => 1000, 'sk_test_legacy' => 500, 'sk_test_only' => 1000 }
    keys = []
    Stripe::Charge.stub(:list, lambda { |_params, opts|
      keys << opts[:api_key]
      stripe_list([api_object(amount: charges.fetch(opts[:api_key]), currency: 'gbp', status: 'succeeded', refunded: false, amount_refunded: 0,
                              payment_intent: 'pi_1', balance_transaction: nil)])
    }) do
      Stripe::ApplicationFee.stub(:list, lambda { |_params, opts|
        stripe_list([api_object(amount: fees.fetch(opts[:api_key]), currency: 'gbp', refunded: false, amount_refunded: 0, balance_transaction: nil)])
      }) do
        yield keys
      end
    end
  end

  test "each platform's contributions are counted apart, so what the legacy platform's owner collects as agent can be read off" do
    with_env(TWO_PLATFORMS) do
      with_stripe_lists do |keys|
        label, total, breakdown = MonthlyContributionsCalculator.calculate_month_data(Date.new(2027, 3, 1))

        assert_equal 'March 2027', label
        assert_equal({ 'direct_stripe_charges' => 100, 'stripe_connect_application_fees' => 10,
                       'legacy_platform_direct_stripe_charges' => 50, 'legacy_platform_stripe_connect_application_fees' => 5 }, breakdown)
        assert_equal 165, total
        assert_equal %w[sk_test_current sk_test_legacy], keys
      end
    end

    with_env(ONE_PLATFORM) do
      with_stripe_lists do |keys|
        _label, total, breakdown = MonthlyContributionsCalculator.calculate_month_data(Date.new(2027, 3, 1))

        assert_equal({ 'direct_stripe_charges' => 100, 'stripe_connect_application_fees' => 10 }, breakdown)
        assert_equal 110, total
        assert_equal %w[sk_test_only], keys
      end
    end
  end

  # Asking organisers to reconnect

  def visit_payments_tab
    visit "/o/#{@organisation.slug}/edit"
    click_link 'Payments'
  end

  test 'an organisation on the legacy platform is asked to reconnect to the current one, and once it has, is not' do
    with_env(TWO_PLATFORMS) do
      connect_organisation(nil)
      sign_in(@account)
      visit_payments_tab

      assert page.has_content?('Dandelion has moved to a new Stripe platform. Reconnect your Stripe account by Mon 31st May 2027')
      reconnect = find_link('Reconnect Stripe')
      assert_equal 'ca_current', Rack::Utils.parse_query(URI(reconnect[:href]).query)['client_id']

      @organisation.set(stripe_platform: StripePlatform::CURRENT)
      visit_payments_tab
      assert page.has_content?('Connected to Stripe')
      assert page.has_no_content?('Dandelion has moved to a new Stripe platform')
    end
  end

  test 'with one platform, a connected organisation is not asked to reconnect' do
    with_env(ONE_PLATFORM) do
      connect_organisation(nil)
      sign_in(@account)
      visit_payments_tab

      assert page.has_content?('Connected to Stripe')
      assert page.has_no_link?('Reconnect Stripe')
    end
  end

  test 'once the legacy platform closes, an organisation still on it is told so and offered to connect again' do
    with_env(LEGACY_CLOSED) do
      connect_organisation(nil)
      sign_in(@account)
      visit_payments_tab

      assert page.has_content?("Your Stripe account was connected to Dandelion's old Stripe platform, which has closed")
      connect = find_link('Connect Stripe')
      assert_equal 'ca_current', Rack::Utils.parse_query(URI(connect[:href]).query)['client_id']
      assert page.has_no_link?('Disconnect')
    end
  end

  test "site admins see who's still on the legacy platform, with their admins' emails, to ask them to reconnect" do
    covers_route 'GET /stats/stripe_platforms'
    with_env(TWO_PLATFORMS) do
      connect_organisation(nil, stripe_user_id: 'acct_legacy')
      @organisation.set(name: 'Still on legacy')
      legacy_admin = @account
      connect_organisation(StripePlatform::CURRENT, stripe_user_id: 'acct_current')
      @organisation.set(name: 'Reconnected')
      FactoryBot.create(:organisation, name: 'Never connected', account: FactoryBot.create(:account))

      sign_in(FactoryBot.create(:account, admin: true))
      visit '/stats/stripe_platforms'

      assert page.has_content?('1 organisation is still connected to the legacy Stripe platform. It closes on Mon 31st May 2027.')
      assert page.has_content?('Still on legacy')
      assert page.has_content?('acct_legacy')
      assert page.has_content?(legacy_admin.email)
      assert page.has_no_content?('Reconnected')
      assert page.has_no_content?('Never connected')
    end
  end
end
