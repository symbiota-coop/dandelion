require_relative '../test_config'
require_relative '../helpers/organisations_helpers'

# Who can create events for an organisation, publish or unlock a submitted or locked event, and cancel or delete one
class EventPublishingPermissionsTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include OrganisationsHelpers

  test 'organisations_for_creating_events includes org when account has event_manager on organisationship' do
    org = FactoryBot.create(:organisation)
    other = add_event_manager(org)
    assert_includes other.organisations_for_creating_events.pluck(:id), org.id
  end

  test 'organisations_for_creating_events includes org when account is org admin on organisationship' do
    covers 'organisations/table-create-events@8599fc'
    org = FactoryBot.create(:organisation)
    other = add_organisation_member(org, admin: true)
    assert_includes other.organisations_for_creating_events.pluck(:id), org.id
  end

  test 'organisations_for_creating_events does not include org for plain follower only' do
    org = FactoryBot.create(:organisation)
    follower = add_organisation_member(org)
    refute_includes follower.organisations_for_creating_events.pluck(:id), org.id
  end

  test 'organisations_for_creating_events includes org from activity admin' do
    org = FactoryBot.create(:organisation)
    activity = FactoryBot.create(:activity, organisation: org)
    other = FactoryBot.create(:account)
    activity.activityships.create!(account: other, admin: true, unsubscribed: false)
    assert_includes other.organisations_for_creating_events.pluck(:id), org.id
  end

  test 'organisations_for_creating_events includes org from local group admin' do
    org = FactoryBot.create(:organisation)
    local_group = FactoryBot.create(:local_group, organisation: org)
    other = FactoryBot.create(:account)
    local_group.local_groupships.create!(account: other, admin: true, unsubscribed: false)
    assert_includes other.organisations_for_creating_events.pluck(:id), org.id
  end

  test 'can_create_events_for_organisation? is false for unrelated activity admin' do
    org = FactoryBot.create(:organisation)
    other_org = FactoryBot.create(:organisation, account: org.account)
    activity = FactoryBot.create(:activity, organisation: other_org)
    other = FactoryBot.create(:account)
    activity.activityships.create!(account: other, admin: true, unsubscribed: false)
    refute Organisation.can_create_events_for_organisation?(org, other)
  end

  test 'event is valid for org-wide create when account has event_manager' do
    covers 'organisations/event-manager-creates-and-edits-events@3f0102'
    org = FactoryBot.create(:organisation, allow_event_submissions: false)
    manager = add_event_manager(org)
    event = FactoryBot.build(:event, organisation: org, account: manager, last_saved_by: manager, duplicate: false)
    assert event.valid?, event.errors.full_messages.join(', ')
  end

  test 'event is invalid for org-wide create when account is only a follower' do
    org = FactoryBot.create(:organisation, allow_event_submissions: false)
    follower = add_organisation_member(org)
    event = FactoryBot.build(:event, organisation: org, account: follower, last_saved_by: follower, duplicate: false)
    refute event.valid?
    assert_includes event.errors[:organisation], "- you don't have permission to create events for this organisation"
  end

  test 'GET /events/new with organisation_id allows event_manager' do
    covers 'organisations/event-manager-creates-and-edits-events@3f0102', 'organisations/table-create-events@8599fc'
    org = FactoryBot.create(:organisation, contribution_not_required: true)
    manager = add_event_manager(org)
    sign_in(manager)
    visit "/events/new?organisation_id=#{org.id}"
    assert page.has_content?('Event title*')
  end

  test 'GET /events/new with organisation_id redirects for plain follower' do
    covers 'organisations/table-create-events@8599fc'
    org = FactoryBot.create(:organisation, contribution_not_required: true)
    follower = add_organisation_member(org)
    sign_in(follower)
    visit "/events/new?organisation_id=#{org.id}"
    assert page.has_current_path?('/events', ignore_query: true)
    assert page.has_content? "don't have permission to create events for this organisation"
  end

  test 'requests that started before a redirect, finishing after it, keep its flash message' do
    org = FactoryBot.create(:organisation, contribution_not_required: true)
    sign_in_with_rack(add_organisation_member(org))
    get '/'
    cookies_before = last_request.env['HTTP_COOKIE']

    get "/events/new?organisation_id=#{org.id}"
    assert last_response.redirect?
    # The favicon and a pagelet, sent with the session from before the redirect
    get '/images/logos/black-on-transparent-sq.png', {}, { 'HTTP_COOKIE' => cookies_before }
    assert last_response.ok?
    get '/', {}, { 'HTTP_COOKIE' => cookies_before, 'HTTP_X_REQUESTED_WITH' => 'XMLHttpRequest' }
    assert last_response.ok?

    get '/events'
    assert_includes last_response.body, 'permission to create events for this organisation'
  end

  test 'org event manager can delete their own event' do
    covers 'organisations/table-delete-events@f21a92'
    covers_route 'POST /e/:slug/destroy'
    org = FactoryBot.create(:organisation)
    manager = add_event_manager(org)
    event = FactoryBot.create(:event, organisation: org, account: manager, last_saved_by: manager)
    sign_in(manager)
    visit "/e/#{event.slug}/delete"
    choose 'Delete event'
    click_button 'Delete event'
    click_button 'Yes, delete event'
    assert page.has_current_path?("/o/#{org.slug}/events", ignore_query: true)
    assert page.has_content?('The event was deleted')
    assert event.reload.deleted?
  end

  test 'org event manager cannot delete another account event' do
    covers 'organisations/table-delete-events@f21a92'
    covers_route 'GET /e/:slug/delete'
    org = FactoryBot.create(:organisation)
    manager = add_event_manager(org)
    event = FactoryBot.create(:event, organisation: org)
    sign_in(manager)
    visit "/e/#{event.slug}/delete"
    assert page.has_content?("Please ask an admin of #{org.name} to cancel or delete the event")
    assert page.has_no_button?('Cancel event')
    refute event.reload.deleted?
  end

  test "the destroy route refuses an event manager deleting another account's event, and anyone signed out" do
    covers 'organisations/table-delete-events@f21a92'
    covers_route 'POST /e/:slug/destroy'
    org = FactoryBot.create(:organisation)
    manager = add_event_manager(org)
    event = FactoryBot.create(:event, organisation: org)
    own_event = FactoryBot.create(:event, organisation: org, account: manager, last_saved_by: manager)

    signed_out = recorded_emails { post "/e/#{event.slug}/destroy", outcome: 'delete' }
    assert_equal "/e/#{event.slug}", URI(last_response.location).path
    assert_empty signed_out

    sign_in_with_rack(manager)
    # The manager admins the event, so it's the delete rule refusing them, not the event's admins
    get "/e/#{event.slug}/delete"
    assert last_response.ok?
    emails = recorded_emails do
      post "/e/#{event.slug}/destroy", outcome: 'delete'
      assert_equal "/e/#{event.slug}", URI(last_response.location).path
      post "/e/#{event.slug}/destroy", outcome: 'cancel'
      assert_equal "/e/#{event.slug}", URI(last_response.location).path
    end
    assert_empty emails
    event = Event.unscoped.find(event.id)
    refute event.deleted?
    refute event.cancelled?

    emails = recorded_emails { post "/e/#{own_event.slug}/destroy", outcome: 'delete' }
    assert_equal "/o/#{org.slug}/events", URI(last_response.location).path
    assert Event.unscoped.find(own_event.id).deleted?
    assert_equal ["#{manager.name} deleted the event #{own_event.name}"], emails.map(&:subject_line)
  end

  test 'org admin can delete any organisation event' do
    covers 'organisations/org-admins-managers-activity-admins-are-event-admins@a32f62', 'organisations/table-delete-events@f21a92'
    org = FactoryBot.create(:organisation)
    manager = add_event_manager(org)
    event = FactoryBot.create(:event, organisation: org, account: manager, last_saved_by: manager)
    sign_in(org.account)
    visit "/e/#{event.slug}/delete"
    choose 'Delete event'
    click_button 'Delete event'
    click_button 'Yes, delete event'
    assert page.has_current_path?("/o/#{org.slug}/events", ignore_query: true)
    assert event.reload.deleted?
  end

  test 'a cancelled event keeps its page, showing the cancellation message' do
    covers 'events/cancel-or-delete-event@69b41c'
    org = FactoryBot.create(:organisation)
    event = FactoryBot.create(:event, organisation: org, account: org.account, last_saved_by: org.account)
    sign_in(org.account)
    visit "/e/#{event.slug}/delete"
    fill_in 'Cancellation notice for event page (optional)', with: "Sorry, the venue flooded.\nWe'll be back in spring."
    click_button 'Cancel event'
    click_button 'Yes, cancel event'
    assert page.has_content?('This event has been cancelled')
    assert page.has_content?('Sorry, the venue flooded.')
    assert page.has_content?(event.name)
    assert event.reload.deleted?
  end

  test 'a deleted event loses its page' do
    covers 'events/cancel-or-delete-event@69b41c'
    org = FactoryBot.create(:organisation)
    event = FactoryBot.create(:event, organisation: org, account: org.account, last_saved_by: org.account)
    sign_in(org.account)
    visit "/e/#{event.slug}/delete"
    assert page.has_field?('Cancellation notice for event page (optional)')
    choose 'Delete event'
    assert page.has_button?('Delete event')
    assert page.has_no_field?('Cancellation notice for event page (optional)')
    click_button 'Delete event'
    click_button 'Yes, delete event'
    assert page.has_content?('The event was deleted')
    visit "/e/#{event.slug}"
    assert page.has_content?("we couldn't find that page")
    assert page.has_no_content?('This event has been cancelled')
  end

  test 'a cancelled event page answers 410 Gone, and only as HTML' do
    covers_route 'GET /e/:slug'
    create_event(prices: [0])
    @event.set(cancelled: true, cancellation_message: "Cancelled, sorry <b>really</b>\nRefunds at https://example.com/refunds")
    @event.destroy
    get "/e/#{@event.slug}"
    assert_equal 410, last_response.status
    # As typed (plain_text_html): escaped, its line breaks kept, and its links made
    assert_includes last_response.body, 'Cancelled, sorry &lt;b&gt;really&lt;/b&gt;<br>Refunds at <a href="https://example.com/refunds">https://example.com/refunds</a>'
    get "/e/#{@event.slug}.json"
    assert_equal 404, last_response.status
  end

  test "a cancelled locked event's page is only for its admins" do
    create_event(prices: [0], locked: true)
    @event.set(cancelled: true, cancellation_message: 'Cancelled, sorry')
    @event.destroy
    get "/e/#{@event.slug}"
    assert last_response.redirect?, last_response.status.to_s
    refute_includes last_response.body, 'Cancelled, sorry'
    sign_in_with_rack(@organisation.account)
    get "/e/#{@event.slug}"
    assert_equal 410, last_response.status
    assert_includes last_response.body, 'Cancelled, sorry'
  end

  test "a submitted event's submitter and facilitators cannot publish it" do
    covers 'organisations/community-event-submissions@e06059', 'organisations/table-publish-submitted@1383ec'
    create_organisation(allow_event_submissions: true)
    submitter = add_organisation_member(@organisation)
    create_event(locked: true)
    @event.set(account_id: submitter.id)
    facilitator = create_facilitator(@event)

    [submitter, facilitator].each do |account|
      sign_in_with_rack(account)
      post "/e/#{@event.slug}/edit", event: { locked: '0' }
      assert last_response.redirect?, last_response.body
      assert @event.reload.locked?, 'a submitted event was published by an event admin'
    end
  end

  test 'event managers are offered publishing a submitted event, and its submitter and facilitators are not' do
    covers 'organisations/community-event-submissions@e06059', 'organisations/table-publish-submitted@1383ec'
    create_organisation(allow_event_submissions: true)
    submitter = add_organisation_member(@organisation)
    create_event(locked: true, prices: [0])
    @event.set(account_id: submitter.id)
    facilitator = create_facilitator(@event)
    manager = add_event_manager(@organisation)

    [submitter, facilitator].each do |account|
      sign_in(account)
      visit "/e/#{@event.slug}/edit"
      assert page.has_content? 'submitted for review'
      assert page.has_no_css? 'label[for="event_locked"]'
    end

    sign_in(manager)
    visit "/e/#{@event.slug}/edit"
    find('label[for="event_locked"]').click
    click_button 'Update event'
    assert page.has_content? 'The event was saved'
    refute @event.reload.locked?
  end

  test 'any event admin can unlock a locked event unless the organisation takes event submissions' do
    covers 'organisations/table-unlock-locked@ec36f3'
    create_event(locked: true, prices: [0])
    facilitator = create_facilitator(@event)

    sign_in(facilitator)
    visit "/e/#{@event.slug}/edit"
    find('label[for="event_locked"]').click
    click_button 'Update event'
    assert page.has_content? 'The event was saved'
    refute @event.reload.locked?

    @event.set(locked: true)
    @organisation.set(allow_event_submissions: true)
    visit "/e/#{@event.slug}/edit"
    assert page.has_content? 'submitted for review'
    assert page.has_no_css? 'label[for="event_locked"]'
  end

  test 'event admins cannot unlock a locked event once the organisation takes event submissions' do
    covers 'organisations/table-unlock-locked@ec36f3'
    create_organisation(allow_event_submissions: true)
    create_event(locked: true)
    facilitator = create_facilitator(@event)

    sign_in_with_rack(facilitator)
    post "/e/#{@event.slug}/edit", event: { locked: '0' }
    assert last_response.redirect?, last_response.body
    assert @event.reload.locked?
  end
end
