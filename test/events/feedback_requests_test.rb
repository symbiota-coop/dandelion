require_relative '../test_config'

class EventFeedbackRequestsTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods

  def create_finished_event_with_tickets
    create_full_event_hierarchy(event_options: { prices: [0], feedback_questions: 'How was it?' })
    @event.set(start_time: 2.days.ago, end_time: 1.day.ago)
    @ill = FactoryBot.create(:account, name: 'Ill Attendee')
    @ill_ticket = @event.tickets.create!(account: @ill, ticket_type: @event.ticket_types.first, payment_completed: true)
    @well = FactoryBot.create(:account, name: 'Well Attendee')
    @event.tickets.create!(account: @well, ticket_type: @event.ticket_types.first, payment_completed: true)
  end

  def feedback_request_recipients
    Delayed::Job.delete_all
    @event.unset(:sent_feedback_requests_at)
    @event.send_feedback_requests(:all)
    emails_sent_by_jobs(:send_feedback_requests).flat_map(&:recipients).sort
  end

  test 'hosts can stop a ticketholder getting the feedback request, and turn it back on' do
    covers 'events/skip-feedback-request@3bf0b2'
    covers_route 'POST /e/:slug/tickets/:ticket_id/skip_feedback_request'
    create_finished_event_with_tickets
    sign_in(@account)

    visit "/e/#{@event.slug}/tickets"
    within(:xpath, "//tr[.//*[contains(., 'Ill Attendee')]]") do
      click_button 'Actions'
      click_link "Don't send feedback email"
    end
    assert page.has_content?('Feedback email off')
    assert_equal true, @ill_ticket.reload.skip_feedback_request
    assert_equal [@well.email], feedback_request_recipients

    within(:xpath, "//tr[.//*[contains(., 'Ill Attendee')]]") do
      click_button 'Actions'
      click_link 'Send feedback email after all'
    end
    assert page.has_link?("Don't send feedback email", visible: :all)
    assert page.has_no_content?('Feedback email off')
    assert_equal false, @ill_ticket.reload.skip_feedback_request
    assert_equal [@ill.email, @well.email].sort, feedback_request_recipients
  end

  test 'someone with another ticket that is not marked still gets the feedback request' do
    covers 'events/skip-feedback-request@3bf0b2'
    create_finished_event_with_tickets
    @ill_ticket.set(skip_feedback_request: true)
    assert_equal [@well.email], feedback_request_recipients

    @event.tickets.create!(account: @ill, ticket_type: @event.ticket_types.first, payment_completed: true)
    assert_equal [@ill.email, @well.email].sort, feedback_request_recipients
  end

  test 'only event admins can stop a ticketholder getting the feedback request' do
    covers_route 'POST /e/:slug/tickets/:ticket_id/skip_feedback_request'
    create_finished_event_with_tickets

    sign_in_with_rack(@well)
    post "/e/#{@event.slug}/tickets/#{@ill_ticket.id}/skip_feedback_request", skip: '1'
    assert_equal false, @ill_ticket.reload.skip_feedback_request

    sign_in_with_rack(@account)
    post "/e/#{@event.slug}/tickets/#{@ill_ticket.id}/skip_feedback_request", skip: '1'
    assert_equal true, @ill_ticket.reload.skip_feedback_request
  end
end
