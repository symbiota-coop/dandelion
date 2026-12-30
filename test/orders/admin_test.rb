require_relative '../test_config'
require_relative '../helpers/orders_helpers'

# What an event's admins can do to its orders and tickets (app/controllers/orders_admin.rb): restore deleted ones, transfer
# an order to another event, resend tickets, change a ticket's name or email and clear the answers to its questions, and
# that nobody else, an admin of another event among them, can do any of it
class OrdersAdminTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include OrdersHelpers

  # How many Order#send_tickets jobs are queued (on: Order, as other jobs' handlers can mention orders and tickets
  # anywhere in the records they carry)
  def queued_ticket_emails
    queued_jobs(:send_tickets, on: 'Order').count
  end

  # An order whose payment didn't complete, removed with its ticket, as a timed-out checkout is
  def create_deleted_incomplete_order
    create_complete_order_with_ticket
    @order.set(payment_completed: false)
    @ticket.set(payment_completed: false)
    @order.prevent_refund = true
    @order.destroy
  end

  # An event of another organisation, with a complete order and ticket of its own
  def create_other_event_order
    other_event = FactoryBot.create(:event, prices: [0])
    order = other_event.orders.create!(account: FactoryBot.create(:account), currency: other_event.currency, value: 0, payment_completed: true)
    ticket = order.tickets.create!(event: other_event, account: order.account, ticket_type: other_event.ticket_types.first, price: 0)
    [other_event, order, ticket]
  end

  # Restoring

  test 'an admin restores and completes a deleted order, its tickets and sends them' do
    create_deleted_incomplete_order
    assert_nil Order.find(@order.id)
    sign_in(@account)

    visit "/e/#{@event.slug}/orders?deleted=1"
    click_button 'Actions'
    click_link 'Restore and complete'
    assert page.has_content? 'No orders found'

    order = Order.find(@order.id)
    assert order.payment_completed
    assert order.restored
    assert Ticket.find(@ticket.id).payment_completed
    assert_equal [[@attendee.email]], emails_sent_by_jobs(:send_tickets, on: 'Order').map(&:recipients)
  end

  test "an admin restores and completes a deleted order whose buyer has deleted their account, sending nothing" do
    create_deleted_incomplete_order
    @event.set(send_order_notifications: true)
    @attendee.destroy
    # nullify skips removed orders, so this one keeps the id of an account that's gone
    assert_nil Order.deleted.find(@order.id).account
    sign_in(@account)

    visit "/e/#{@event.slug}/orders?deleted=1"
    assert page.has_content? '(deleted account)'
    click_button 'Actions'
    click_link 'Restore and complete'
    assert page.has_content? 'No orders found'

    order = Order.find(@order.id)
    assert order.payment_completed
    assert order.restored
    assert_equal 1, queued_ticket_emails
    assert_empty emails_sent_by_jobs(:send_tickets, on: 'Order')
    assert_equal 0, queued_jobs(:send_notification, on: 'Order').count
  end

  test "the deleted orders list says what became of late payments, and only offers to restore orders that can be" do
    covers 'events/restore-not-during-refund@9d3699', 'events/restore-interrupted-payment@db2b3f',
           'events/restore-not-if-maybe-refunded@f81f30'
    create_deleted_incomplete_order
    order = Order.deleted.find(@order.id)
    sign_in(@account)

    { 'Late payment being processed' => { completing_at: 1.minute.ago, declined_at: 1.minute.ago },
      'Late payment refunded' => { completing_at: nil, declined_at: 1.hour.ago },
      'Late payment may have been refunded' => { completing_at: 1.hour.ago, declined_at: 1.hour.ago } }.each do |state, fields|
      order.set(fields)
      visit "/e/#{@event.slug}/orders?deleted=1"
      assert page.has_css? '#orders .badge', text: state
      assert page.has_no_css? '#orders button', text: 'Actions'
    end

    order.set(refund_tracked: true)
    visit "/e/#{@event.slug}/orders?deleted=1"
    assert page.has_css? '#orders .badge', text: 'Late payment interrupted'
    click_button 'Actions'
    click_link 'Restore and complete'
    popover = page.document.find('.popover')
    assert popover.has_content? 'Check with your payment provider first'
    popover.click_button 'Restore and complete'
    assert page.has_content? 'No orders found'
    assert Order.find(@order.id).payment_completed
  end

  test 'restoring and completing an order releases the tickets a quantity formula links to it, and emails their waitlist' do
    covers 'events/formula-counts-confirmed-only@b492ab'
    create_deleted_incomplete_order
    @event.set(allow_ticket_type_waitlists: true)
    @event.ticket_types.first.set(name: 'Leader', quantity: 1)
    follower = FactoryBot.create(:ticket_type, event: Event.find(@event.id), name: 'Follower', quantity: 10, description: '[=Leader*1]')
    waiter = FactoryBot.create(:account)
    TicketTypeWaitship.create!(ticket_type: follower, account: waiter)
    assert_equal 0, TicketType.find(follower.id).effective_quantity
    assert_equal true, TicketType.find(follower.id).sold_out_cache
    assert_equal false, Event.find(@event.id).sold_out_cache
    Delayed::Job.delete_all
    sign_in(@account)

    visit "/e/#{@event.slug}/orders?deleted=1"
    click_button 'Actions'
    click_link 'Restore and complete'
    assert page.has_content? 'No orders found'

    # The only Leader ticket is sold, and has released a Follower one
    assert_equal 0, TicketType.find(@ticket.ticket_type_id).remaining
    assert_equal 1, TicketType.find(follower.id).effective_quantity
    assert_equal false, TicketType.find(follower.id).sold_out_cache
    assert_equal false, Event.find(@event.id).sold_out_cache
    emails = emails_sent_by_jobs(:send_ticket_type_waitlist_tickets_available).select { |email| email.recipients.any? }
    assert_equal [[waiter.email]], emails.map(&:recipients)
  end

  test 'the deleted orders list shows when each order was deleted' do
    create_complete_order_with_ticket
    @order.prevent_refund = true
    @order.destroy
    Order.deleted.find(@order.id).set(deleted_at: Time.utc(2026, 1, 2, 12))
    sign_in(@account)

    visit "/e/#{@event.slug}/orders?deleted=1"
    assert page.has_css? '#orders th', text: 'Deleted at'
    # Shown in the admin's time zone, so at noon UTC the date is the same anywhere near it
    assert page.has_css? '#orders td', text: 'Fri 2nd Jan 2026'

    visit "/e/#{@event.slug}/orders"
    assert page.has_css? '#orders th', text: 'Created at'
    assert page.has_no_css? '#orders th', text: 'Deleted at'
  end

  test 'the deleted tickets list shows when each ticket was deleted, and which timed out' do
    create_complete_order_with_ticket
    @ticket.set(payment_completed: true)
    @ticket.destroy
    Ticket.deleted.find(@ticket.id).set(deleted_at: Time.utc(2026, 1, 2, 12))
    timed_out = @order.tickets.create!(event: @event, account: @attendee, ticket_type: @event.ticket_types.first, price: 0)
    timed_out.set(payment_completed: false)
    timed_out.destroy
    Ticket.deleted.find(timed_out.id).set(deleted_at: Time.utc(2026, 2, 3, 12))
    sign_in(@account)

    visit "/e/#{@event.slug}/tickets?deleted=1"
    assert page.has_css? '#tickets th', text: 'Deleted at'
    # Shown in the admin's time zone, so at noon UTC the date is the same anywhere near it
    assert page.has_css? '#tickets td', text: 'Fri 2nd Jan 2026'
    assert page.has_css? '#tickets td', text: 'Tue 3rd Feb 2026'
    assert_equal 1, page.all('#tickets td i[title="Timed out"]').count

    visit "/e/#{@event.slug}/tickets"
    assert page.has_css? '#tickets th', text: 'Created at'
    assert page.has_no_css? '#tickets th', text: 'Deleted at'
  end

  test 'a restored ticket counts against the event capacity' do
    create_complete_order_with_ticket
    @ticket.set(payment_completed: true)
    @event.update_attributes!(capacity: 1)
    @ticket.destroy
    assert_equal 1, Event.find(@event.id).places_remaining
    refute Event.find(@event.id).sold_out_cache
    sign_in(@account)

    visit "/e/#{@event.slug}/tickets?deleted=1"
    click_button 'Actions'
    click_link 'Restore'
    assert page.has_content? 'No tickets found'

    assert Ticket.find(@ticket.id)
    event = Event.find(@event.id)
    assert_equal 0, event.places_remaining
    assert event.sold_out_cache
  end

  test "an event admin can't restore another event's order or ticket through their own event" do
    covers_route 'POST /e/:slug/orders/:order_id/restore_and_complete', 'POST /e/:slug/orders/:order_id/recover_and_complete'
    covers_route 'POST /e/:slug/tickets/:ticket_id/restore'
    create_complete_order
    facilitator = create_facilitator(@event)
    other_event, other_order, other_ticket = create_other_event_order
    other_order.prevent_refund = true
    other_order.destroy
    sign_in_with_rack(facilitator)

    # Their event has no deleted order or ticket with that id
    %w[restore_and_complete recover_and_complete].each do |action|
      post "/e/#{@event.slug}/orders/#{other_order.id}/#{action}"
      assert_equal 404, last_response.status
    end
    post "/e/#{@event.slug}/tickets/#{other_ticket.id}/restore"
    assert_equal 404, last_response.status

    assert_nil Order.find(other_order.id)
    assert_nil Ticket.find(other_ticket.id)
    assert_equal 0, queued_ticket_emails

    # Nor through the other event, which they don't admin
    %w[restore_and_complete recover_and_complete].each do |action|
      post "/e/#{other_event.slug}/orders/#{other_order.id}/#{action}"
      assert last_response.redirect?
    end
    post "/e/#{other_event.slug}/tickets/#{other_ticket.id}/restore"
    assert last_response.redirect?
    assert_nil Order.find(other_order.id)
    assert_nil Ticket.find(other_ticket.id)
  end

  # Transferring

  test 'an admin transfers an order, its tickets and its donations to another event of the organisation, freeing its place' do
    create_complete_order_with_ticket
    @ticket.set(payment_completed: true)
    donation = @order.donations.create!(account: @attendee, event: @event, amount: 5)
    @event.update_attributes!(capacity: 1)
    assert Event.find(@event.id).sold_out_cache
    create_event(prices: [0], as: :new_event)
    sign_in(@account)

    visit "/e/#{@event.slug}/orders"
    click_button 'Actions'
    click_link 'Transfer to another event'
    assert page.has_content? "Transfer #{@attendee.name}'s order"
    select @new_event.summary, from: 'order_event_id'
    click_button 'Update order'
    assert page.has_content? 'The order was transferred.'

    order = Order.find(@order.id)
    assert_equal @new_event.id, order.event_id
    assert order.transferred
    ticket = Ticket.find(@ticket.id)
    assert_equal @new_event.id, ticket.event_id
    assert ticket.transferred
    assert_nil ticket.ticket_type_id
    donation = Donation.find(donation.id)
    assert_equal @new_event.id, donation.event_id
    assert donation.transferred
    refute Event.find(@event.id).sold_out_cache
    assert_equal [[@attendee.email]], emails_sent_by_jobs(:send_tickets, on: 'Order').map(&:recipients)
  end

  test 'an admin transfers an order whose buyer has deleted their account, sending nothing' do
    create_complete_order_with_ticket
    @attendee.destroy
    assert_nil Order.find(@order.id).account_id
    create_event(prices: [0], as: :new_event)
    sign_in(@account)

    visit "/e/#{@event.slug}/orders"
    assert page.has_content? '(deleted account)'
    click_button 'Actions'
    click_link 'Transfer to another event'
    assert page.has_content? 'Transfer this order'
    select @new_event.summary, from: 'order_event_id'
    click_button 'Update order'
    assert page.has_content? 'The order was transferred.'

    order = Order.find(@order.id)
    assert_equal @new_event.id, order.event_id
    assert order.transferred
    ticket = Ticket.find(@ticket.id)
    assert_equal @new_event.id, ticket.event_id
    assert ticket.transferred
    assert_equal 1, queued_ticket_emails
    assert_empty emails_sent_by_jobs(:send_tickets, on: 'Order')
  end

  test "the transfer page offers only the organisation's other events the account admins" do
    covers_route 'GET /orders/:id/transfer'
    create_complete_order
    facilitator = create_facilitator(@event)
    create_event(prices: [0], as: :admined_event)
    @admined_event.event_facilitations.create!(account: facilitator)
    create_event(prices: [0], as: :unadmined_event)
    sign_in(facilitator)

    visit "/orders/#{@order.id}/transfer"
    assert page.has_select? 'order_event_id', with_options: [@admined_event.summary]
    assert page.has_no_select? 'order_event_id', with_options: [@unadmined_event.summary]
    assert page.has_no_select? 'order_event_id', with_options: [@event.summary]
  end

  test 'the transfer page says so when there is no other event to transfer to, rather than offering an empty form' do
    create_complete_order
    sign_in(@account)

    visit "/orders/#{@order.id}/transfer"
    assert page.has_content? "There are no other upcoming events of #{@event.organisation.name} that you admin"
    assert page.has_no_button? 'Update order'
  end

  test "an order can't be transferred without an event to transfer it to" do
    create_complete_order_with_ticket
    create_event(prices: [0], as: :new_event)
    sign_in_with_rack(@account)

    post "/orders/#{@order.id}/transfer"
    assert_equal 404, last_response.status
    assert_equal @event.id, Order.find(@order.id).event_id
    assert_equal @event.id, Ticket.find(@ticket.id).event_id
    refute Order.find(@order.id).transferred
    assert_equal 0, queued_ticket_emails

    post "/orders/#{@order.id}/transfer", order: { event_id: @new_event.id }
    assert last_response.redirect?
    assert_equal @new_event.id, Order.find(@order.id).event_id
  end

  test "an order can't be transferred to an event its admin doesn't admin, or of another organisation" do
    covers_route 'POST /orders/:id/transfer'
    create_complete_order_with_ticket
    facilitator = create_facilitator(@event)
    create_event(prices: [0], as: :unadmined_event)
    other_event, other_order, = create_other_event_order
    other_event.event_facilitations.create!(account: facilitator)
    sign_in_with_rack(facilitator)

    post "/orders/#{@order.id}/transfer", order: { event_id: @unadmined_event.id }
    assert_equal 403, last_response.status
    # Another organisation's event, even one they admin
    post "/orders/#{@order.id}/transfer", order: { event_id: other_event.id }
    assert_equal 404, last_response.status
    assert_equal @event.id, Order.find(@order.id).event_id
    assert_equal @event.id, Ticket.find(@ticket.id).event_id
    refute Order.find(@order.id).transferred

    # Nor can the admin of one event transfer another event's order, to theirs or any
    sign_in_with_rack(create_facilitator(@unadmined_event))
    get "/orders/#{@order.id}/transfer"
    assert last_response.redirect?
    post "/orders/#{@order.id}/transfer", order: { event_id: @unadmined_event.id }
    assert last_response.redirect?
    assert_equal @event.id, Order.find(@order.id).event_id
    assert_equal other_event.id, Order.find(other_order.id).event_id
    assert_equal 0, queued_ticket_emails
  end

  # Resending tickets

  test 'an admin resends the tickets for an order' do
    create_complete_order_with_ticket
    sign_in(@account)

    visit "/e/#{@event.slug}/orders"
    click_button 'Actions'
    click_link 'Resend order confirmation'
    assert page.has_content? 'The tickets for the order were resent.'

    emails = emails_sent_by_jobs(:send_tickets, on: 'Order')
    assert_equal [[@attendee.email]], emails.map(&:recipients)
  end

  test "a facilitator who can't see a buyer's email isn't shown it when the buyer has been sent too many tickets" do
    covers 'organisations/attendee-emails-admins-and-managers-only@10b712'
    covers_route 'POST /orders/:id/send_tickets'
    create_complete_order_with_ticket
    facilitator = create_facilitator(@event)
    refute Order.email_viewer?(@order, facilitator)
    use_up_tickets_from_organisers(@attendee.email, left: 1)
    sign_in(facilitator)

    visit "/e/#{@event.slug}/orders"
    click_button 'Actions'
    click_link 'Resend order confirmation'
    assert page.has_content? 'The tickets for the order were resent.'
    assert_equal 1, queued_ticket_emails

    click_button 'Actions'
    click_link 'Resend order confirmation'
    assert page.has_content? "This person has been sent several tickets in the last hour, so we didn't email this one."
    # The HTML, as has_no_content? would wait for the toast to hide and pass
    refute_includes page.html, @attendee.email
    assert_equal 1, queued_ticket_emails
  end

  test 'resending the tickets for an order whose buyer has deleted their account says there is no one to send them to' do
    create_complete_order_with_ticket
    @attendee.destroy
    sign_in(@account)

    visit "/e/#{@event.slug}/orders"
    assert page.has_content? '(deleted account)'
    click_button 'Actions'
    click_link 'Resend order confirmation'
    assert page.has_content? "The order's buyer has deleted their account, so there's no one to send the tickets to."
    assert_equal 0, queued_ticket_emails
  end

  test "an event admin can't resend another event's tickets" do
    covers_route 'POST /orders/:id/send_tickets'
    create_complete_order
    facilitator = create_facilitator(@event)
    _, other_order, = create_other_event_order
    sign_in_with_rack(facilitator)

    post "/orders/#{other_order.id}/send_tickets"
    assert last_response.redirect?
    assert_equal 0, queued_ticket_emails
  end

  # Editing tickets

  test "an admin changes a ticket's name and email" do
    create_complete_order_with_ticket
    sign_in(@account)

    visit "/e/#{@event.slug}/tickets"
    click_button 'Actions'
    click_link 'Change name or email'
    fill_in 'ticket_name', with: 'Ticket Holder'
    fill_in 'ticket_email', with: 'holder@example.com'
    click_button 'Update ticket'
    assert page.has_content? 'The ticket was updated.'

    ticket = Ticket.find(@ticket.id)
    assert_equal 'Ticket Holder', ticket.name
    assert_equal 'holder@example.com', ticket.email
  end

  test "an admin changing a ticket's name and email keeps its booked price and the price they set" do
    covers 'events/transfer-keeps-ticket-price@cea9e2'
    create_complete_order
    sliding_scale = @event.ticket_types.create!(name: 'Sliding scale', range_min: 10, range_max: 30, quantity: 10)
    ticket = @order.tickets.create!(event: @event, account: @attendee, ticket_type: sliding_scale, price: 10, payment_completed: true)
    assert_equal 10.0, ticket.discounted_price
    # The admin sets the ticket's price on the Tickets page (POST /tickets/:id/price), then raises the type's minimum
    ticket.set(discounted_price: 7.5)
    sliding_scale.update!(range_min: 15)
    sign_in(@account)

    visit "/e/#{@event.slug}/tickets"
    click_button 'Actions'
    click_link 'Change name or email'
    fill_in 'ticket_name', with: 'Ticket Holder'
    fill_in 'ticket_email', with: 'holder@example.com'
    click_button 'Update ticket'
    assert page.has_content? 'The ticket was updated.'

    ticket = Ticket.find(ticket.id)
    assert_equal 'holder@example.com', ticket.email
    assert_equal 10.0, ticket.price
    assert_equal 7.5, ticket.discounted_price
  end

  test "an event admin can't see or change another event's ticket" do
    covers_route 'GET /tickets/:id/edit'
    covers_route 'POST /tickets/:id/edit'
    create_complete_order
    facilitator = create_facilitator(@event)
    _, _, other_ticket = create_other_event_order
    sign_in_with_rack(facilitator)

    get "/tickets/#{other_ticket.id}/edit"
    assert last_response.redirect?
    post "/tickets/#{other_ticket.id}/edit", ticket: { name: 'Hijacked', email: 'hijacked@example.com' }
    assert last_response.redirect?

    ticket = Ticket.find(other_ticket.id)
    refute_equal 'Hijacked', ticket.name
    refute_equal 'hijacked@example.com', ticket.email
  end

  # Clearing answers

  test "an admin clears the answers to the event's questions, on its orders only" do
    create_complete_order
    @order.set(answers: [['Dietary needs?', 'Vegan']])
    _, other_order, = create_other_event_order
    other_order.set(answers: [['Dietary needs?', 'None']])
    sign_in(@account)

    visit "/e/#{@event.slug}/orders"
    assert page.has_content? 'Vegan'
    find("a[href='/e/#{@event.slug}/orders/clear_answers']").click
    page.document.find('.popover').click_button 'Confirm'
    wait_until('the answers to be cleared') { Order.find(@order.id).answers.nil? }
    visit "/e/#{@event.slug}/orders"
    assert page.has_content? 'Displaying 1 order'
    assert page.has_no_content? 'Vegan'

    assert_equal [['Dietary needs?', 'None']], Order.find(other_order.id).answers
  end

  test "an event admin can't clear another event's answers" do
    covers_route 'POST /e/:slug/orders/clear_answers'
    create_complete_order
    facilitator = create_facilitator(@event)
    other_event, other_order, = create_other_event_order
    other_order.set(answers: [['Dietary needs?', 'None']])
    sign_in_with_rack(facilitator)

    post "/e/#{other_event.slug}/orders/clear_answers"
    assert last_response.redirect?
    assert_equal [['Dietary needs?', 'None']], Order.find(other_order.id).answers
  end
end
