require_relative '../test_config'
require_relative '../helpers/orders_helpers'

# What Mollie and GoCardless refunds do when the provider refuses them, and when our own code fails: a refusal emails
# the event's contacts that the refund failed, and any other error raises, so it's reported as a bug. Their clients
# are real, with only their HTTP answered by stubs, so they raise the errors they would. PayPal's are in
# test/payments/paypal_checkout_test.rb
class OrderRefundProviderErrorsTest < ActiveSupport::TestCase
  include OrdersHelpers

  JSON_HEADERS = { 'Content-Type' => 'application/json' }.freeze

  def assert_failed_refund_email(emails, order, error_text)
    failed = emails.sole
    assert_equal "Refund failed: #{order.account.name} in #{@event.name}", failed.subject_line
    assert_includes failed.recipients, @account.email
    refute_includes failed.recipients, order.account.email
    assert_includes failed.html, error_text
  end

  # Mollie

  # Mollie's client makes its requests with Net::HTTP: this answers them with status and body, yielding the requests
  def with_mollie_api(status, body)
    requests = []
    http = Net::HTTP.new('api.mollie.com', 443)
    http.define_singleton_method(:request) do |request|
      requests << request
      response = Net::HTTPResponse::CODE_TO_OBJ[status.to_s].new('1.1', status.to_s, '')
      response.instance_variable_set(:@body, body.to_json)
      response.instance_variable_set(:@read, true)
      response
    end
    Net::HTTP.stub :new, http do
      yield requests
    end
  end

  test 'a refund Mollie refuses emails the event contacts the error, not the buyer a confirmation' do
    covers 'events/refund-failure-email@176a81', 'events/refund-confirmation-email@e7eb67'
    create_event(prices: [10])
    order = create_order_paid_with(@event, mollie_payment_id: 'tr_mollie')
    refusal = { status: 422, title: 'Unprocessable Entity', detail: 'The payment has been refunded in full already', field: 'amount' }

    emails = with_mollie_api(422, refusal) do |requests|
      recorded_emails { order.refund }.tap do
        assert_equal ['/v2/payments/tr_mollie/refunds'], requests.map(&:path)
      end
    end

    assert_failed_refund_email(emails, order, 'The payment has been refunded in full already')
  end

  test 'a refund Mollie makes emails the buyer a confirmation' do
    covers 'events/refund-confirmation-email@e7eb67'
    create_event(prices: [10])
    order = create_order_paid_with(@event, mollie_payment_id: 'tr_mollie')

    emails = with_mollie_api(201, { resource: 'refund', id: 're_1', status: 'pending', amount: { value: '10.00', currency: 'GBP' } }) do
      recorded_emails { order.refund }
    end

    assert_equal [order.account.email], emails.sole.recipients
    assert_includes emails.sole.html, 'A refund of £10 has been issued'
  end

  test 'an error of our own in a Mollie refund raises, rather than emailing that the refund failed' do
    create_event(prices: [10])
    order = create_order_paid_with(@event, mollie_payment_id: 'tr_mollie')

    emails = with_mollie_api(201, {}) do |requests|
      EventPaymentMethod::Mollie.stub :amount_hash, proc { raise NoMethodError, "undefined method 'to_d' for nil" } do
        recorded_emails do
          assert_raises(NoMethodError) { order.refund }
        end
      end.tap { assert_empty requests }
    end

    assert_empty emails
  end

  # GoCardless

  # A real GoCardless client, its HTTP answered by define_stubs (given Faraday's test stubs and the requests so far)
  def with_gocardless_api(define_stubs)
    requests = []
    stubs = Faraday::Adapter::Test::Stubs.new { |stub| define_stubs.call(stub, requests) }
    client = GoCardlessPro::Client.new(access_token: 'gc_token', http_adapter: [:test, stubs])
    GoCardlessPro::Client.stub :new, proc { |options| options[:access_token] == 'gc_token' ? client : flunk("GoCardless client made with #{options.inspect}") } do
      yield requests
    end
  end

  def gocardless_refund_stubs(status, body)
    lambda do |stub, requests|
      stub.get('/payments/PM123') do |env|
        requests << env
        [200, JSON_HEADERS, { payments: { id: 'PM123', amount: 1000, amount_refunded: 0 } }.to_json]
      end
      stub.post('/refunds') do |env|
        requests << env
        [status, JSON_HEADERS, body.to_json]
      end
    end
  end

  def create_gocardless_order
    create_organisation(gocardless_access_token: 'gc_token')
    create_event(prices: [10])
    create_order_paid_with(@event, gocardless_payment_id: 'PM123')
  end

  test 'a refund GoCardless refuses emails the event contacts the error, not the buyer a confirmation' do
    covers 'events/refund-failure-email@176a81', 'events/refund-confirmation-email@e7eb67'
    order = create_gocardless_order
    refusal = { error: { message: 'Validation failed', type: 'validation_failed', code: 422, request_id: 'req_1',
                         errors: [{ field: 'total_amount_confirmation', message: 'does not match the refunded total' }] } }

    emails = with_gocardless_api(gocardless_refund_stubs(422, refusal)) do |requests|
      recorded_emails { order.refund }.tap do
        assert_equal(['/payments/PM123', '/refunds'], requests.map { |env| env.url.path })
      end
    end

    assert_failed_refund_email(emails, order, 'Validation failed')
  end

  test 'a refund GoCardless makes emails the buyer a confirmation' do
    covers 'events/refund-confirmation-email@e7eb67'
    order = create_gocardless_order

    emails = with_gocardless_api(gocardless_refund_stubs(201, { refunds: { id: 'RF1', amount: 1000 } })) do |requests|
      recorded_emails { order.refund }.tap do
        assert_equal 1000, JSON.parse(requests.last.request_body)['refunds']['amount']
      end
    end

    assert_equal [order.account.email], emails.sole.recipients
    assert_includes emails.sole.html, 'A refund of £10 has been issued'
  end

  test 'a GoCardless refund for an organisation with no access token emails the event contacts that it failed' do
    covers 'events/refund-failure-email@176a81'
    order = create_gocardless_order
    @organisation.set(gocardless_access_token: nil)
    order = Order.find(order.id)

    emails = with_gocardless_api(gocardless_refund_stubs(201, {})) do |requests|
      recorded_emails { order.refund }.tap { assert_empty requests }
    end

    assert_failed_refund_email(emails, order, 'No GoCardless access token')
  end

  test 'an error of our own in a GoCardless refund raises, rather than emailing that the refund failed' do
    order = create_gocardless_order

    emails = GoCardlessPro::Client.stub :new, proc { raise ArgumentError, 'unknown keyword: :acces_token' } do
      recorded_emails do
        assert_raises(ArgumentError) { order.refund }
      end
    end

    assert_empty emails
  end
end
