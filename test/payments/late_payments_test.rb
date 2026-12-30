require_relative '../test_config'
require_relative '../helpers/bookings_helpers'
require_relative '../helpers/checkout_webhook_helpers'
require_relative '../helpers/race_helpers'

# Payments that arrive after their unpaid order was deleted (OrderLatePayments): the order is restored if the discount
# code it used is still there, and otherwise the payment is refunded, once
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

  def discount_with_code(code: 'ONCE', maximum_uses: 1)
    @event.discount_codes.create!(code: code, percentage_discount: 90, maximum_uses: maximum_uses)
    { applied_discount_code: code }
  end

  test 'a one-use discount code completes one late payment, and the others are refunded once each' do
    covers 'events/late-payment-restores-order@5e5765', 'events/late-payment-refunded@bbfef3'
    ticket_form = discount_with_code
    orders = %w[tr_1 tr_2 tr_3].map { |id| expired_order(id, ticket_form: ticket_form) }

    with_mollie do |refunds|
      assert_empty(recorded_emails { pay('tr_1') })
      assert completed?(orders[0])

      emails = recorded_emails { pay('tr_2') }
      buyers, organisers = emails.partition { |email| email.recipients.include?(@buyer.email) }
      assert_includes buyers.sole.html, 'Your payment of £10'
      assert_includes organisers.sole.recipients, @account.email
      assert_includes organisers.sole.html, "So we've refunded the payment via Mollie"
      emails.each { |email| assert_includes email.html, 'The discount code it used has since been used up' }

      pay('tr_3')
      # Mollie sending its webhooks again
      assert_empty(recorded_emails { %w[tr_1 tr_2 tr_3].each { |id| pay(id) } })
      assert_equal [['tr_2', '10.00'], ['tr_3', '10.00']], listed(refunds)
    end

    assert completed?(orders[0])
    orders.drop(1).each { |order| assert_declined(order) }
    assert_equal 1, DiscountCode.find_by(code: 'ONCE').orders.count
  end

  test 'a late payment for an order made when there was credit, which it used, restores it as it was' do
    order = expired_order('tr_1')
    order.set(credit_applied: 90, value: 10)

    with_mollie do |refunds|
      pay('tr_1')
      assert_empty listed(refunds)
    end
    assert completed?(order)
    assert_equal 10, Order.find(order.id).total
  end

  test 'a late payment whose discount code was deleted is refunded' do
    covers 'events/late-payment-refunded@bbfef3'
    order = expired_order('tr_1', ticket_form: discount_with_code(maximum_uses: nil))
    DiscountCode.find_by(code: 'ONCE').destroy

    with_mollie do |refunds|
      pay('tr_1')
      assert_equal [['tr_1', '10.00']], listed(refunds)
    end
    assert_declined(order)
  end

  test 'a late payment whose discount code still has a use left, or with no discount, restores its order' do
    covers 'events/late-payment-restores-order@5e5765'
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
    ticket_form = discount_with_code
    expired_order('tr_1', ticket_form: ticket_form)
    order = expired_order('tr_2', ticket_form: ticket_form)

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

  test 'the email about a late payment gives the address of the buyer only to those who can see it' do
    covers 'organisations/attendee-emails-admins-and-managers-only@10b712'
    @event.set(show_emails: false)
    facilitator = create_facilitator(@event)
    site_admin = FactoryBot.create(:account, admin: true)
    ticket_form = discount_with_code
    orders = %w[tr_1 tr_2 tr_3 tr_4].map { |id| expired_order(id, ticket_form: ticket_form) }
    assert_empty(orders.select { |order| Order.unscoped.find(order.id).opt_in_facilitator })

    refuse = ->(_params) { raise Mollie::Exception, 'Not enough balance' }
    with_mollie { pay('tr_1') }
    { 'tr_2' => [{}, "So we've refunded the payment via Mollie"],
      'tr_3' => [{ refund: refuse }, "we've confirmed the order at the discounted price"] }.each do |id, (mollie, outcome)|
      emails = with_mollie(**mollie) { recorded_emails { pay(id) } }.reject { |email| email.recipients.include?(@buyer.email) }
      shown, hidden = emails.partition { |email| email.recipients.include?(@account.email) }.map(&:sole)

      assert_equal [@account.email, site_admin.email].sort, shown.recipients.sort
      assert_includes shown.html, %(<a href="mailto:#{@buyer.email}")
      assert_equal [facilitator.email], hidden.recipients
      refute_includes hidden.html, @buyer.email
      refute_includes hidden.html, 'mailto:'
      [shown, hidden].each do |email|
        assert_includes email.html, @buyer.name
        assert_includes email.html, outcome
      end
    end

    # A buyer who agreed to share it with the facilitators
    Order.unscoped.find(orders.last.id).set(opt_in_facilitator: true)
    email = with_mollie { recorded_emails { pay('tr_4') } }.reject { |sent| sent.recipients.include?(@buyer.email) }.sole
    assert_includes email.recipients, facilitator.email
    assert_includes email.html, %(<a href="mailto:#{@buyer.email}")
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
    covers 'events/late-payment-refunded@bbfef3'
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
    covers 'events/late-payment-refunded@bbfef3'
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

  test 'late payments at once with a one-use discount code: one is completed and the other refunded' do
    5.times do |i|
      buyer = FactoryBot.create(:account)
      ticket_form = discount_with_code(code: "ONCE#{i}")
      orders = ["tr_#{i}a", "tr_#{i}b"].map { |id| expired_order(id, buyer: buyer, ticket_form: ticket_form) }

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

  # Makes an admin's request to restore a deleted order. Whether the page they're sent back to says it was refused
  def refused?(action, order)
    post "/e/#{@event.slug}/orders/#{order.id}/#{action}"
    assert last_response.redirect?, last_response.body
    header 'Accept', 'text/html' # not JSON, as booking set
    get "/e/#{@event.slug}/orders"
    assert last_response.ok?
    last_response.body.include?('as a payment for it is being processed')
  end

  def confirmations
    queued_jobs(:send_tickets, on: Order).count
  end

  test "an admin can't restore an order while its late payment is being refunded, or once it has been" do
    covers 'events/restore-not-during-refund@9d3699'
    covers_route 'POST /e/:slug/orders/:order_id/restore_and_complete'
    order = expired_order('tr_1', ticket_form: discount_with_code)
    DiscountCode.find_by(code: 'ONCE').destroy
    sign_in_with_rack(@account)
    asked = Queue.new
    answer = Queue.new
    pausing = lambda do |_params|
      asked << true
      answer.pop
      api_object(id: 're_1')
    end

    with_mollie(refund: pausing) do |refunds|
      webhook = Thread.new { Order.unscoped.find(order.id).complete_or_restore }
      asked.pop
      assert_equal :processing, Order.unscoped.find(order.id).late_payment_state
      %w[restore_and_complete recover_and_complete].each { |action| assert refused?(action, order) }
      assert_declined(order)

      answer << true
      webhook.join
      assert_equal :refunded, Order.unscoped.find(order.id).late_payment_state
      %w[restore_and_complete recover_and_complete].each { |action| assert refused?(action, order) }
      assert_equal 1, refunds.size
    end
    assert_declined(order)
    assert_equal 0, confirmations
  end

  test 'an order an admin has restored is not refunded when its payment arrives, though its discount code is gone' do
    covers 'events/admin-restores-expired-order@15a86c'
    order = expired_order('tr_1', ticket_form: discount_with_code)
    DiscountCode.find_by(code: 'ONCE').destroy
    sign_in_with_rack(@account)

    refute refused?('restore_and_complete', order)
    assert completed?(order)
    with_mollie do |refunds|
      pay('tr_1')
      assert_equal 0, refunds.size
    end
    assert completed?(order)
    assert_equal 1, confirmations
  end

  test 'a payment and two admins restoring its order at once complete it once' do
    order = expired_order('tr_1')
    with_mollie do
      results = race(3) do |index, wait|
        copy = Order.unscoped.find(order.id)
        wait.call
        index.zero? ? copy.complete_or_restore : copy.restore_and_complete
      end
      assert_empty results.grep(Exception)
    end
    assert completed?(order)
    assert_equal 1, confirmations
  end

  test 'an admin can recover an order whose late payment was interrupted 15 minutes ago, being refunded or not' do
    covers 'events/restore-interrupted-payment@db2b3f'
    covers_route 'POST /e/:slug/orders/:order_id/recover_and_complete'
    orders = %w[tr_1 tr_2].map { |id| expired_order(id) }
    sign_in_with_rack(@account)
    orders.zip([nil, 14.minutes.ago]).each do |order, declined_at|
      deleted = Order.unscoped.find(order.id)
      deleted.set(completing_at: 14.minutes.ago, declined_at: declined_at, refund_tracked: declined_at.present?)
      assert_equal :processing, deleted.late_payment_state
      assert refused?('recover_and_complete', order)
      refute completed?(order)

      deleted.set(completing_at: 16.minutes.ago)
      assert_equal :interrupted, deleted.late_payment_state
      assert refused?('restore_and_complete', order)
      refute completed?(order)

      refute refused?('recover_and_complete', order)
      assert completed?(order)
      assert_nil Order.find(order.id).declined_at
      assert_equal true, Order.find(order.id).tickets.sole.payment_completed
    end
    assert_equal 2, confirmations
  end

  test "an admin can't recover an order whose late payment was refunded before refunds ended the order's claim" do
    covers 'events/restore-not-if-maybe-refunded@f81f30'
    covers_route 'POST /e/:slug/orders/:order_id/recover_and_complete'
    order = expired_order('tr_1', ticket_form: discount_with_code)
    DiscountCode.find_by(code: 'ONCE').destroy
    with_mollie do |refunds|
      pay('tr_1')
      assert_equal 1, refunds.size
    end
    # As a successful refund left it then
    declined = Order.unscoped.find(order.id)
    declined.set(completing_at: 1.hour.ago, declined_at: 1.hour.ago)
    declined.unset(:refund_tracked)
    declined_at = Order.unscoped.find(order.id).declined_at
    sign_in_with_rack(@account)

    assert_equal :maybe_refunded, Order.unscoped.find(order.id).late_payment_state
    %w[restore_and_complete recover_and_complete].each { |action| assert refused?(action, order) }
    assert_declined(order)
    assert_equal declined_at, Order.unscoped.find(order.id).declined_at
    assert_equal 0, confirmations

    # The same order, were its refund known to have been interrupted
    Order.unscoped.find(order.id).set(refund_tracked: true)
    refute refused?('recover_and_complete', order)
    assert completed?(order)
    assert_equal 1, confirmations
  end

  test 'an order whose refund failed, and which then could not be restored, is left for an admin to recover' do
    order = expired_order('tr_1', ticket_form: discount_with_code)
    DiscountCode.find_by(code: 'ONCE').destroy
    late = Order.unscoped.find(order.id)

    with_mollie(refund: ->(_params) { raise Mollie::Exception, 'Not enough balance' }) do |refunds|
      reported = []
      ErrorReporting.stub(:capture_exception, ->(e, **) { reported << e.message }) do
        late.stub(:restore_with_tickets, -> { raise 'boom' }) { late.complete_or_restore }
      end
      assert_includes reported, 'boom'
      assert_equal 1, refunds.size
    end

    left = Order.unscoped.find(order.id)
    assert_equal :processing, left.late_payment_state
    left.set(completing_at: 16.minutes.ago)
    assert_equal true, left.recover_and_complete
    assert completed?(order)
  end

  test 'an admin restoring an order that fails can try again' do
    order = expired_order('tr_1')
    failing = Order.unscoped.find(order.id)
    failing.stub(:restore_with_tickets, -> { raise 'boom' }) do
      assert_raises(RuntimeError) { failing.restore_and_complete }
    end
    refute completed?(order)
    assert_equal true, Order.unscoped.find(order.id).restore_and_complete
    assert completed?(order)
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
end
