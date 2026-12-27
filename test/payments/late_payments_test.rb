require_relative '../test_config'
require_relative '../helpers/bookings_helpers'
require_relative '../helpers/checkout_webhook_helpers'
require_relative '../helpers/race_helpers'

# Payments that arrive after their unpaid order was deleted (OrderLatePayments): the order is restored if the credit and
# discount code it used are still there, and otherwise the payment is refunded, once
class LatePaymentsTest < ActiveSupport::TestCase
  include Rack::Test::Methods
  include BookingsHelpers
  include CheckoutWebhookHelpers
  include RaceHelpers

  setup do
    create_organisation(mollie_api_key: 'test_molliekey')
    create_event(prices: [100], suggested_donation: 0)
    @buyer = FactoryBot.create(:account)
  end

  def mollie_payment(id)
    api_object(id: id, checkout_url: "https://www.mollie.com/checkout/#{id}", paid?: true)
  end

  # Books a ticket with Mollie, and lets the order expire unpaid
  def expired_order(payment_id, buyer: @buyer, ticket_form: {})
    sign_in_with_rack(buyer)
    Mollie::Payment.stub(:create, mollie_payment(payment_id)) do
      post_purchase(@event, buyer, payment_method: 'mollie', confirmed_duplicate: true, ticket_form: ticket_form)
    end
    assert_equal 200, last_response.status, last_response.body
    expire(@event.orders.find_by(mollie_payment_id: payment_id))
  end

  def expire(order)
    order.set(created_at: (Order::UNPAID_HOLD + 1.minute).ago)
    Order.destroy_expired_holds
    assert_nil Order.find(order.id)
    order
  end

  # Mollie, answering the refunds asked for with refund (raising what it raises), and yielding what they were
  def with_mollie(refund: ->(_params) { api_object(id: 're_1') })
    refunds = Queue.new
    create = lambda do |params|
      refunds << [params[:payment_id], params[:amount][:value]]
      refund.call(params)
    end
    Mollie::Payment.stub(:get, ->(id, **) { mollie_payment(id) }) do
      Mollie::Payment::Refund.stub(:create, create) { yield refunds }
    end
  end

  def pay(payment_id)
    post "/o/#{@organisation.slug}/mollie_webhook", id: payment_id
    assert_equal 200, last_response.status
  end

  def listed(queue)
    Array.new(queue.size) { queue.pop }
  end

  def completed?(order)
    Order.find(order.id)&.payment_completed || false
  end

  def assert_declined(order)
    declined = Order.unscoped.find(order.id)
    assert declined.deleted?
    assert_equal false, declined.payment_completed
    assert declined.declined_at
    assert_equal 0, @event.tickets.and(order_id: order.id).count
  end

  def credit_balance(buyer = @buyer)
    @organisation.organisationships.find_by(account: buyer).credit_balance
  end

  def discount_with_code(maximum_uses: 1)
    @event.discount_codes.create!(code: 'ONCE', percentage_discount: 90, maximum_uses: maximum_uses)
    { applied_discount_code: 'ONCE' }
  end

  test 'credit spent on one late payment is not spent again on others, which are refunded once each' do
    covers 'events/late-payment-restores-order@d8f3c5', 'events/late-payment-refunded@087470'
    grant_credit(@buyer, amount: 90)
    orders = %w[tr_1 tr_2 tr_3].map { |id| expired_order(id) }
    assert_equal [90, 90, 90], orders.map(&:credit_applied)

    with_mollie do |refunds|
      assert_empty(recorded_emails { pay('tr_1') })
      assert completed?(orders[0])
      assert_equal 0, credit_balance

      emails = recorded_emails { pay('tr_2') }
      buyers, organisers = emails.partition { |email| email.recipients.include?(@buyer.email) }
      assert_includes buyers.sole.html, 'Your payment of £10'
      assert_includes buyers.sole.html, 'The credit it used has since been spent'
      refute_includes buyers.sole.html, 'discount code'
      assert_includes organisers.sole.recipients, @account.email
      assert_includes organisers.sole.html, "So we've refunded the payment via Mollie"

      pay('tr_3')
      # Mollie sending its webhooks again
      assert_empty(recorded_emails { %w[tr_1 tr_2 tr_3].each { |id| pay(id) } })
      assert_equal [['tr_2', '10.00'], ['tr_3', '10.00']], listed(refunds)
    end

    assert completed?(orders[0])
    orders.drop(1).each { |order| assert_declined(order) }
    assert_equal 0, credit_balance
  end

  test 'a one-use discount code completes one late payment, and the others are refunded' do
    covers 'events/late-payment-refunded@087470'
    ticket_form = discount_with_code
    orders = %w[tr_1 tr_2].map { |id| expired_order(id, ticket_form: ticket_form) }

    with_mollie do |refunds|
      pay('tr_1')
      emails = recorded_emails { pay('tr_2') }
      assert_equal [['tr_2', '10.00']], listed(refunds)
      assert_equal 2, emails.size
      emails.each { |email| assert_includes email.html, 'The discount code it used has since been used up' }
    end

    assert completed?(orders[0])
    assert_declined(orders[1])
    assert_equal 1, DiscountCode.find_by(code: 'ONCE').orders.count
  end

  test 'a late payment whose discount code was deleted is refunded' do
    covers 'events/late-payment-refunded@087470'
    order = expired_order('tr_1', ticket_form: discount_with_code(maximum_uses: nil))
    DiscountCode.find_by(code: 'ONCE').destroy

    with_mollie do |refunds|
      pay('tr_1')
      assert_equal [['tr_1', '10.00']], listed(refunds)
    end
    assert_declined(order)
  end

  test 'a late payment whose discount code still has a use left, or with no discount, restores its order' do
    covers 'events/late-payment-restores-order@d8f3c5'
    orders = [expired_order('tr_code', ticket_form: discount_with_code), expired_order('tr_full')]
    assert_equal [10, 100], orders.map(&:value)

    with_mollie do |refunds|
      %w[tr_code tr_full].each { |id| pay(id) }
      assert_empty listed(refunds)
    end

    orders.each do |order|
      assert completed?(order)
      assert_equal true, Order.find(order.id).tickets.sole.payment_completed
      assert_nil Order.find(order.id).declined_at
    end
    assert_equal 2, queued_jobs(:send_tickets, on: Order).count
  end

  test 'if the provider refuses the refund, the order is restored and the organisers are told' do
    covers 'events/late-payment-not-refundable@dd76d5'
    grant_credit(@buyer, amount: 90)
    expired_order('tr_1')
    order = expired_order('tr_2')

    with_mollie(refund: ->(_params) { raise Mollie::Exception, 'Not enough balance' }) do |refunds|
      pay('tr_1')
      email = recorded_emails { pay('tr_2') }.sole
      refute_includes email.recipients, @buyer.email
      assert_includes email.recipients, @account.email
      assert_includes email.html, 'Not enough balance'
      assert_includes email.html, "we've confirmed the order at the discounted price"

      assert_empty(recorded_emails { pay('tr_2') })
      assert_equal 1, refunds.size
    end
    assert completed?(order)
    assert_equal true, Order.find(order.id).tickets.sole.payment_completed
  end

  test 'a crypto payment, which cannot be refunded here, restores the order and tells the organisers' do
    covers 'events/late-payment-not-refundable@dd76d5'
    @event.discount_codes.create!(code: 'ONCE', percentage_discount: 90, maximum_uses: 1)
    code = DiscountCode.find_by(code: 'ONCE')
    order = create_incomplete_order(@event, value: 10, currency: 'USDC', evm_secret: '1234', discount_code: code)
    expire(order)
    create_incomplete_order(@event, value: 10, discount_code: code)
    assert code.exhausted?

    emails = Organisation.stub(:evm_transactions, [['USDC', order.evm_value]]) do
      recorded_emails { Organisation.find(@organisation.id).check_evm_account }
    end

    assert_includes emails.sole.html, 'refund this payment automatically'
    refute_includes emails.sole.recipients, order.account.email
    assert completed?(order)
  end

  test 'an instant bank payment is refunded by the payment its webhook names' do
    covers 'events/late-payment-refunded@087470'
    @organisation.set(gocardless_access_token: 'token', gocardless_endpoint_secret: 'secret')
    code = @event.discount_codes.create!(code: 'ONCE', percentage_discount: 90, maximum_uses: 1)
    order = expire(create_incomplete_order(@event, value: 10, gocardless_payment_request_id: 'PRQ1', discount_code: code))
    code.destroy
    refunds = []
    client = api_object(payments: Object.new, refunds: Object.new)
    client.payments.define_singleton_method(:get) { |_id| Struct.new(:amount_refunded).new(0) }
    client.refunds.define_singleton_method(:create) { |params:| refunds << params }

    body = { events: [{ id: 'EV1', resource_type: 'payments', action: 'confirmed', links: { payment: 'PM1', payment_request: 'PRQ1' } }] }.to_json
    header 'Webhook-Signature', OpenSSL::HMAC.hexdigest('SHA256', 'secret', body)
    header 'Content-Type', 'application/json'
    GoCardlessPro::Client.stub(:new, client) { 2.times { post "/o/#{@organisation.slug}/gocardless_webhook", body } }

    assert_equal [{ amount: 1000, total_amount_confirmation: 1000, links: { payment: 'PM1' } }], refunds
    assert_declined(order)
  end

  test 'a PayPal payment is refunded by its capture' do
    covers 'events/late-payment-refunded@087470'
    @organisation.set(paypal_client_id: 'id', paypal_secret: 'secret')
    code = @event.discount_codes.create!(code: 'ONCE', percentage_discount: 90, maximum_uses: 1)
    order = expire(create_incomplete_order(@event, value: 10, paypal_order_id: 'PP1', discount_code: code))
    code.destroy
    refunds = []
    client = Object.new
    client.define_singleton_method(:get_order) do |_id|
      { 'id' => 'PP1', 'status' => 'COMPLETED', 'purchase_units' => [{ 'payments' => { 'captures' => [{ 'id' => 'CAP1', 'status' => 'COMPLETED' }] } }] }
    end
    client.define_singleton_method(:refund_capture) { |id, amount:, currency:| refunds << [id, amount, currency] }

    Paypal.stub(:new, client) do
      2.times { deliver_paypal_webhook(@organisation, event_type: 'CHECKOUT.ORDER.COMPLETED', resource: { id: 'PP1' }) }
    end

    assert_equal [['CAP1', 10, 'GBP']], refunds
    assert_declined(order)
  end

  test 'an error emailing about a refund does not refund it again' do
    order = expired_order('tr_1', ticket_form: discount_with_code)
    DiscountCode.find_by(code: 'ONCE').destroy

    with_mollie do |refunds|
      reported = []
      ErrorReporting.stub(:capture_exception, ->(e, **) { reported << e.message }) do
        Mailer.stub(:deliver, ->(*, **) { raise 'Mailgun is down' }) { pay('tr_1') }
      end
      assert_equal ['Mailgun is down'] * 2, reported
      pay('tr_1')
      assert_equal 1, refunds.size
    end
    assert_declined(order)
  end

  test 'late payments at once for the same credit: one is completed and the other refunded' do
    5.times do |i|
      buyer = FactoryBot.create(:account)
      grant_credit(buyer, amount: 90)
      orders = ["tr_#{i}a", "tr_#{i}b"].map { |id| expired_order(id, buyer: buyer) }

      with_mollie do |refunds|
        results = race(2) do |index, wait|
          order = Order.unscoped.find(orders[index].id)
          wait.call
          order.complete_or_restore
        end
        assert_empty results.grep(Exception)
        assert_equal 1, refunds.size
      end
      assert_equal 1, (orders.count { |order| completed?(order) })
      assert_equal 0, credit_balance(buyer)
    end
  end

  test 'a webhook delivered several times at once refunds the payment once' do
    order = expired_order('tr_1', ticket_form: discount_with_code)
    DiscountCode.find_by(code: 'ONCE').destroy

    with_mollie do |refunds|
      results = race(4) do |_index, wait|
        copy = Order.unscoped.find(order.id)
        wait.call
        copy.complete_or_restore
      end
      assert_empty results.grep(Exception)
      assert_equal 1, refunds.size
    end
    assert_declined(order)
  end

  test 'a late payment waits for bookings using its code, and raises for the provider to retry if they take too long' do
    order = expired_order('tr_1', ticket_form: discount_with_code)
    code = DiscountCode.find_by(code: 'ONCE')
    taken = Queue.new
    release = Queue.new
    thread = Thread.new { RecordLock.hold(code) { (taken << true) && release.pop } }
    taken.pop
    RecordLock.stub(:wait, 0.2) do
      assert_raises(RecordLock::Busy) { Order.unscoped.find(order.id).complete_or_restore }
    end
    assert_nil Order.find(order.id)
    release << true
    thread.join

    with_mollie do |refunds|
      pay('tr_1')
      assert_equal 0, refunds.size
    end
    assert completed?(order)
  end

  # With euros to the pound at this rate, and other rates as they are
  def with_euros_per_pound(rate, &)
    get_rate = Money.default_bank.method(:get_rate)
    rates = { %w[GBP EUR] => rate, %w[EUR GBP] => 1 / rate }
    Money.default_bank.stub(:get_rate, ->(from, to, *) { rates[[from.to_s, to.to_s]] || get_rate.call(from, to) }, &)
  end

  def spend_credit(amount, currency: 'GBP')
    @event.orders.create!(account: @buyer, currency: currency, value: 0, credit_applied: amount, payment_completed: true)
  end

  test 'a late payment restores its order when rates have moved since, on credit spent earlier in another currency' do
    covers 'events/late-payment-restores-order@d8f3c5'
    @organisation.set(currency: 'GBP')
    grant_credit(@buyer, amount: 100)
    spend_credit(60, currency: 'EUR')
    order = with_euros_per_pound(1.2) { expired_order('tr_1') }
    assert_equal 50, order.credit_applied
    assert_equal({ 'EUR_GBP' => 1 / 1.2 }, order.credit_exchange_rates)

    with_euros_per_pound(1.15) do
      assert_equal Money.new(47_83, 'GBP'), credit_balance
      with_mollie do |refunds|
        pay('tr_1')
        assert_empty listed(refunds)
      end
    end
    assert completed?(order)
  end

  test 'a late payment in another currency is refunded if even a little of its credit has been spent, and otherwise not' do
    covers 'events/late-payment-restores-order@d8f3c5', 'events/late-payment-refunded@087470'
    @organisation.set(currency: 'GBP')
    create_event(prices: [100], suggested_donation: 0, currency: 'EUR')
    grant_credit(@buyer, amount: 80, currency: 'GBP')
    orders = with_euros_per_pound(1.2) { %w[tr_1 tr_2].map { |id| expired_order(id) } }
    assert_equal [96, 96], orders.map(&:credit_applied)

    spent = spend_credit(3)
    with_euros_per_pound(1.2) do
      with_mollie do |refunds|
        pay('tr_1')
        assert_equal [['tr_1', '4.00']], listed(refunds)
      end
    end
    assert_declined(orders[0])

    spent.destroy
    with_euros_per_pound(1.1) do
      with_mollie do |refunds|
        pay('tr_2')
        assert_empty listed(refunds)
      end
    end
    assert completed?(orders[1])
  end

  test 'credit is enough at the rates it was applied at, or at the rates now, and to the penny in one currency' do
    @organisation.set(currency: 'GBP')
    grant_credit(@buyer, amount: 90)
    organisationship = @organisation.organisationships.find_by(account: @buyer)
    assert organisationship.covers_credit?(Money.new(90_00, 'GBP'))
    refute organisationship.covers_credit?(Money.new(90_01, 'GBP'))

    applied = Money.new(108_00, 'EUR')
    rates = { 'GBP_EUR' => 1.2 }
    with_euros_per_pound(1.15) do
      refute organisationship.covers_credit?(applied)
      assert organisationship.covers_credit?(applied, exchange_rates: rates)
      refute organisationship.covers_credit?(applied + Money.new(1, 'EUR'), exchange_rates: rates)
    end

    # Some has been spent, but the pounds left are worth more euros now
    spend_credit(5)
    with_euros_per_pound(1.2) { refute organisationship.covers_credit?(applied, exchange_rates: rates) }
    with_euros_per_pound(1.3) { assert organisationship.covers_credit?(applied, exchange_rates: rates) }
  end
end
