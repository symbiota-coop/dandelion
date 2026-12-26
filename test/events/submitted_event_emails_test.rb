require_relative '../test_config'
require_relative '../helpers/bookings_helpers'

# Who an event emails, and at whose request: while an event someone submitted waits to be approved, they can't have it
# email anyone else, by any route, and what any event's admins send is capped
class SubmittedEventEmailsTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include BookingsHelpers

  # @event, submitted by @submitter to @organisation (of @account) for review, with a ticketholder's @ticket and @order
  def create_submitted_event(**)
    create_organisation(allow_event_submissions: true)
    @submitter = FactoryBot.create(:account)
    create_event(account: @submitter, last_saved_by: @submitter, locked: true, prices: [0], feedback_questions: 'How was it?', **)
    @holder = FactoryBot.create(:account)
    @order = @event.orders.create!(account: @holder, payment_completed: true)
    @ticket = @event.tickets.create!(account: @holder, order: @order, ticket_type: @event.ticket_types.first, payment_completed: true)
    assert Event.admin?(@event, @submitter)
    Delayed::Job.delete_all
  end

  def create_ticket_for(email)
    post "/e/#{@event.slug}/create_ticket", ticket: { name: 'New Person', email: email, ticket_type_id: @event.ticket_types.first.id.to_s, price: '0' }
  end

  # A new order of a ticket to @event, someone else's
  def order_of_someone
    account = FactoryBot.create(:account)
    order = @event.orders.create!(account: account, payment_completed: true)
    @event.tickets.create!(account: account, order: order, ticket_type: @event.ticket_types.first, payment_completed: true)
    order
  end

  # Each request that would have @event email someone other than whoever makes it, given an order of someone's to make it for
  def emailing_requests
    other_event = FactoryBot.create(:event, organisation: @organisation, account: @submitter, last_saved_by: @account)
    assert Event.emailer?(other_event, @submitter)
    {
      'create_ticket' => ->(_order) { create_ticket_for('stranger@example.net') },
      'send_ticket' => ->(order) { post "/tickets/#{order.tickets.first.id}/send_ticket" },
      'send_tickets' => ->(order) { post "/orders/#{order.id}/send_tickets" },
      'resend_feedback_email' => ->(order) { post "/e/#{@event.slug}/resend_feedback_email/#{order.account_id}" },
      'resend_all_feedback_emails' => ->(_order) { post "/e/#{@event.slug}/resend_all_feedback_emails" },
      'transfer' => ->(order) { post "/orders/#{order.id}/transfer", order: { event_id: other_event.id.to_s } },
      'restore_and_complete' => lambda { |order|
        order.destroy
        post "/e/#{@event.slug}/orders/#{order.id}/restore_and_complete"
      }
    }
  end

  # How many jobs that email people each of those requests queues, by name
  def emails_queued_by(requests)
    requests.to_h do |name, request|
      order = order_of_someone
      Delayed::Job.delete_all
      request.call(order)
      yield if block_given?
      [name, queued_jobs(/send_ticket|send_tickets|send_feedback_requests/).count]
    end
  end

  test "someone who submitted an event can't have it email anyone until it's approved, and its approvers can" do
    covers 'organisations/submitted-events-email-no-one@9810bf', 'organisations/approvers-can-email-from-submitted-events@74c0e5'
    covers_route 'POST /e/:slug/create_ticket', 'POST /tickets/:id/send_ticket', 'POST /orders/:id/send_tickets', 'POST /e/:slug/resend_feedback_email/:account_id',
                 'POST /e/:slug/resend_all_feedback_emails', 'POST /e/:slug/orders/:order_id/restore_and_complete', 'POST /orders/:id/transfer'
    create_submitted_event
    requests = emailing_requests

    sign_in_with_rack(@submitter)
    assert_equal(requests.transform_values { 0 }, emails_queued_by(requests) { assert_redirected_to @event.path })
    assert_nil Account.find_by(email: 'stranger@example.net')
    assert_equal requests.length, @event.orders.count, 'An order was transferred or restored'

    sign_in_with_rack(@account)
    assert_equal(requests.transform_values { 1 }, emails_queued_by(requests))
    assert Account.find_by(email: 'stranger@example.net')
  end

  test 'once the event is approved, whoever submitted it can create tickets and write mails' do
    create_submitted_event
    @event.set(locked: false)
    sign_in_with_rack(@submitter)
    create_ticket_for('stranger@example.net')
    assert_equal(['stranger@example.net'], emails_sent_by_jobs(/send_ticket/).flat_map(&:recipients))
    get "/pmails/new?event_id=#{@event.id}"
    assert last_response.ok?
  end

  test "a submitted event's mailer is closed to whoever submitted it, new mails and ones already written" do
    covers_route 'GET /e/:slug/pmails', 'POST /pmails/new', 'POST /pmails/:pmail_id/edit'
    create_submitted_event
    fields = { from: 'Trusted Org <me@example.org>', subject: 'Hello', body: '<p>Hi</p>', to_option: "event:#{@event.id}" }
    written = Pmail.create!(account: @account, organisation: @organisation, **fields)
    requests = lambda do
      get "/e/#{@event.slug}/pmails"
      listed = last_response
      post "/pmails/new?event_id=#{@event.id}", pmail: fields
      created = last_response
      post "/pmails/#{written.id}/edit?event_id=#{@event.id}", pmail: { subject: 'Hello' }, send: 1
      [listed, created, last_response]
    end

    sign_in_with_rack(@submitter)
    requests.call.each { |response| assert_equal @event.path, URI(response.location).path }
    assert_equal 1, @organisation.pmails.count
    assert_nil written.reload.requested_send_at
    # Nor through the model, whichever page the request names
    assert_includes Pmail.new(account: @submitter, organisation: @organisation, **fields).tap(&:valid?).errors.attribute_names, :to_option

    sign_in_with_rack(@account)
    listed, created, = requests.call
    assert listed.ok?
    assert_match %r{\A/pmails/\w+/edit\z}, URI(created.location).path
    assert written.reload.requested_send_at
    assert_includes recorded_email { run_jobs(:send_pmail) }.recipients, @holder.email
  end

  test 'whoever submitted an event can book it for themselves before approval, but not for anyone else' do
    covers 'organisations/submitted-events-email-no-one@9810bf'
    covers_route 'POST /e/:slug/purchase'
    create_submitted_event
    stranger = FactoryBot.build(:account)

    sign_in_with_rack(@submitter)
    post_purchase(@event, stranger)
    assert_equal 403, last_response.status
    assert_nil Account.find_by(email: stranger.email)

    post_purchase(@event, @submitter)
    assert_equal 200, last_response.status
    assert_equal [@submitter.email], emails_sent_by_jobs(/send_tickets/).flat_map(&:recipients)

    # An address they've signed up with but not confirmed may be someone else's
    @submitter.set(email_confirmed: false)
    post_purchase(@event, @submitter, confirmed_duplicate: true)
    assert_equal 403, last_response.status

    sign_in_with_rack(@account)
    post_purchase(@event, stranger)
    assert_equal 200, last_response.status
  end

  test "a submitted event's ticketholders' addresses and waitlist aren't emailed before it's approved" do
    covers_route 'POST /e/:slug/orders/:order_id/ticketholders/:ticket_id/email'
    create_submitted_event(send_ticketholder_confirmation: true)
    waiter = FactoryBot.create(:account)
    @event.waitships.create!(account: waiter)
    change_email = lambda do |email|
      Delayed::Job.delete_all
      post "/e/#{@event.slug}/orders/#{@order.public_id}/ticketholders/#{@ticket.public_id}/email", email: email
      assert_equal 200, last_response.status
      queued_jobs(:send_ticket).count
    end
    sign_in_with_rack(@submitter)
    assert_equal 0, change_email.call('one@example.net')
    assert_empty(recorded_emails { @event.send_waitlist_tickets_available_without_delay })

    @event.set(locked: false)
    assert_equal 1, change_email.call('two@example.net')
    assert_equal([waiter.email], recorded_emails { Event.find(@event.id).send_waitlist_tickets_available_without_delay }.flat_map(&:recipients))
  end

  test 'before approval, whoever submitted the event sees no buttons for creating tickets or mailing' do
    create_submitted_event
    sign_in(@submitter)
    visit "#{@event.path}/tickets?create_ticket=1"
    assert page.has_content?(@holder.name)
    assert page.has_no_button?('Create a ticket')
    assert page.has_no_css?('#create-ticket', visible: :all)
    assert page.has_no_css?("a[href='#{@event.path}/pmails']", visible: :all)
    assert page.has_no_css?("a[href='/tickets/#{@ticket.id}/send_ticket']", visible: :all)
    visit "#{@event.path}/pmails"
    assert page.has_content?('This event is waiting to be approved')

    sign_in(@account)
    visit "#{@event.path}/tickets?create_ticket=1"
    assert page.has_css?('#create-ticket', visible: true)
    assert page.has_css?("a[href='#{@event.path}/pmails']", visible: :all)
    assert page.has_css?("a[href='/tickets/#{@ticket.id}/send_ticket']", visible: :all)
  end

  test "an event's other admins keep what they have while it's locked, where the organisation takes no submissions" do
    create_event(locked: true, prices: [0])
    sign_in_with_rack(create_facilitator(@event))
    create_ticket_for('stranger@example.net')
    assert_equal(['stranger@example.net'], emails_sent_by_jobs(/send_ticket/).flat_map(&:recipients))
  end

  test "tickets for people who've never signed in stop at the site's limit, and other people's don't" do
    covers 'events/tickets-to-newcomers-capped@8bcb4f'
    create_event(prices: [0])
    member = FactoryBot.create(:account, has_signed_in: true)
    sign_in_with_rack(@account)
    limits = SiteLimit::LIMITS.merge(tickets_to_newcomers: SiteLimit::LIMITS[:tickets_to_newcomers].merge(limit: 2))
    alerts = []
    stub_const(SiteLimit, :LIMITS, limits) do
      SiteLimit.stub(:alert, ->(kind, _limit) { alerts << kind }) do
        3.times { |i| create_ticket_for("stranger#{i}@example.net") }
        create_ticket_for(member.email)
      end
    end
    assert_equal ['stranger0@example.net', 'stranger1@example.net', member.email].sort, emails_sent_by_jobs(/send_ticket/).flat_map(&:recipients).sort
    assert_nil Account.find_by(email: 'stranger2@example.net')
    assert_equal [:tickets_to_newcomers], alerts
  end

  test 'one address is emailed the tickets created for it only so many times an hour' do
    covers 'events/created-tickets-emailed-limit@26eede'
    create_event(prices: [0])
    limit = RecipientLimit::LIMITS[:ticket_from_organiser][:limit]
    sign_in_with_rack(@account)
    (limit + 1).times { create_ticket_for('stranger@example.net') }
    assert_equal limit + 1, @event.tickets.count
    assert_equal limit, queued_jobs(:send_ticket).count
    post "/tickets/#{@event.tickets.first.id}/send_ticket"
    assert_equal limit, queued_jobs(:send_ticket).count
    create_ticket_for('someone-else@example.net')
    assert_equal limit + 1, queued_jobs(:send_ticket).count
  end
end
