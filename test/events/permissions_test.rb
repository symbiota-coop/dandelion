require_relative '../test_config'
require_relative '../helpers/organisations_helpers'

# Who is an event admin, and what each kind of event admin can do on the organisation's and the event's pages
class EventPermissionsTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include OrganisationsHelpers

  test 'event_manager is event admin for organisation event' do
    covers 'organisations/event-manager-creates-and-edits-events@3f0102', 'organisations/org-admins-managers-activity-admins-are-event-admins@a32f62'
    org = FactoryBot.create(:organisation)
    manager = add_event_manager(org)
    event = FactoryBot.create(:event, organisation: org)
    assert Event.admin?(event, manager)
  end

  test 'event_manager is email viewer when show_emails is false' do
    covers 'organisations/attendee-emails-admins-and-managers-only@10b712', 'organisations/table-see-attendee-emails@ae1847'
    org = FactoryBot.create(:organisation)
    manager = add_event_manager(org)
    event = FactoryBot.create(:event, organisation: org, show_emails: false)
    assert Event.email_viewer?(event, manager)
  end

  test 'cohost event_manager is email viewer when show_emails is false' do
    covers 'organisations/attendee-emails-admins-and-managers-only@10b712'
    org = FactoryBot.create(:organisation)
    cohost = FactoryBot.create(:organisation)
    manager = add_event_manager(cohost)
    event = FactoryBot.create(:event, organisation: org, show_emails: false)
    event.cohostships.create!(organisation: cohost)
    assert Event.email_viewer?(event, manager)
  end

  def organisation_admin_pages(organisation)
    {
      'settings' => "/o/#{organisation.slug}/edit",
      'followers' => "/o/#{organisation.slug}/followers",
      'bans' => "/o/#{organisation.slug}/banned_emails",
      'mailer' => "/o/#{organisation.slug}/pmails",
      'orders' => "/o/#{organisation.slug}/orders",
      'discount codes' => "/o/#{organisation.slug}/discount_codes",
      'activities' => "/activities/new?organisation_id=#{organisation.id}",
      'local groups' => "/local_groups/new?organisation_id=#{organisation.id}",
      'carousels' => "/o/#{organisation.slug}/carousels",
      'tiers' => "/o/#{organisation.slug}/tiers",
      'deletion' => "/o/#{organisation.slug}/delete"
    }
  end

  test 'only organisation admins can open the organisation settings, followers, bans, mailer, orders, discount codes, activities, local groups, carousels, tiers and deletion pages' do
    covers 'organisations/event-manager-creates-and-edits-events@3f0102', 'organisations/table-edit-organisation-settings@169353', 'organisations/table-manage-followers-credits-bans@7b2dbd', 'organisations/table-organisation-mailer@64db60', 'organisations/table-organisation-orders-discount-codes@1ea827', 'organisations/table-activities-local-groups-carousels-tiers@49b568', 'organisations/table-delete-organisation@467e21', 'events/facilitator-no-organisation-access@ec2446'
    covers_route 'GET /o/:slug/carousels'
    create_event
    manager = add_event_manager(@organisation)
    facilitator = create_facilitator(@event)

    [manager, facilitator].each do |account|
      sign_in_with_rack(account)
      organisation_admin_pages(@organisation).each do |page, path|
        get path
        assert last_response.redirect?, "#{page} page was open to #{account == manager ? 'an event manager' : 'a facilitator'}"
        assert_includes last_response.location, "/o/#{@organisation.slug}"
      end
    end

    sign_in_with_rack(@account)
    organisation_admin_pages(@organisation).each do |page, path|
      get path
      assert last_response.ok?, "#{page} page was not open to an organisation admin (#{last_response.status})"
    end
  end

  test 'only organisation admins can add or remove admins, grant event manager, give credit or delete the organisation' do
    covers 'organisations/table-manage-followers-credits-bans@7b2dbd', 'organisations/table-add-remove-organisation-admins@a0a094', 'organisations/table-grant-event-manager@4e7638', 'organisations/table-delete-organisation@467e21'
    covers_route 'POST /o/:slug/event_manager/:organisationship_id'
    covers_route 'POST /o/:slug/organisationships/admin'
    covers_route 'POST /o/:slug/organisationships/unadmin'
    covers_route 'POST /organisationships/:id/credit/:plus_or_minus'
    create_event
    manager = add_event_manager(@organisation)
    facilitator = create_facilitator(@event)
    follower = add_organisation_member(@organisation)
    followership = @organisation.organisationships.find_by(account: follower)
    other_admin = add_organisation_member(@organisation, admin: true)

    [manager, facilitator].each do |account|
      sign_in_with_rack(account)
      post "/o/#{@organisation.slug}/organisationships/admin", organisationship: { account_id: follower.id.to_s }
      post "/o/#{@organisation.slug}/organisationships/unadmin", account_id: other_admin.id.to_s
      post "/o/#{@organisation.slug}/event_manager/#{followership.id}", event_manager: '1'
      post "/organisationships/#{followership.id}/credit/plus", amount: '10'
      post "/o/#{@organisation.slug}/destroy", organisation_name: @organisation.name
    end
    followership.reload
    refute followership.admin
    refute followership.event_manager
    assert_equal 0, followership.creditings.count
    assert Organisation.admin?(@organisation, other_admin)
    assert Organisation.find(@organisation.id)
  end

  test 'organisation admins can add and remove admins, grant event manager and give credit' do
    covers 'organisations/table-manage-followers-credits-bans@7b2dbd', 'organisations/table-add-remove-organisation-admins@a0a094', 'organisations/table-grant-event-manager@4e7638'
    covers_route 'GET /o/:slug/event_manager/:organisationship_id'
    covers_route 'GET /o/:slug/organisationships/admins'
    create_organisation
    follower = add_organisation_member(@organisation)
    follower.set(name: 'Fern Follower', has_signed_in: true)
    followership = @organisation.organisationships.find_by(account: follower)
    other_admin = add_organisation_member(@organisation, admin: true)
    admins_box = "[data-pagelet-url='/o/#{@organisation.slug}/organisationships/admins']"

    sign_in(@account)
    visit "/o/#{@organisation.slug}"
    within(admins_box) do
      find('.remove-role-toggle').click
      select "#{other_admin.name} (#{other_admin.username})", from: 'account_id'
      click_button_and_confirm 'Remove admin'
    end
    assert page.has_css? "#{admins_box} .add-role-toggle"
    assert page.has_no_css? "#{admins_box} img[alt='#{other_admin.name}']"
    refute Organisation.admin?(@organisation, other_admin)

    visit "/o/#{@organisation.slug}/followers"
    find("#organisationship-event-manager-#{followership.id}").click
    # The switch saves as it's flicked, and its box comes back with it on
    assert page.has_css? "#organisationship-event-manager-#{followership.id}[checked]"
    assert followership.reload.event_manager

    visit "/organisationships/#{followership.id}/credit_balance"
    find('.lead a', match: :first).click
    find('#plus-credit input').send_keys('10', :enter)
    assert page.has_css? '.lead .badge', text: '10'
    assert_equal 1, followership.creditings.count

    visit "/o/#{@organisation.slug}"
    within(admins_box) { find('.add-role-toggle').click }
    choose_in_lookup('organisationship_account_id', follower.name)
    within(admins_box) { click_button 'Add admin' }
    assert page.has_css? "#{admins_box} img[alt='#{follower.name}']"
    assert followership.reload.admin
  end

  test 'event stats are open to organisation admins and event managers but not other event admins' do
    covers 'organisations/table-event-stats@3be66e', 'events/facilitator-no-organisation-access@ec2446'
    create_event
    manager = add_event_manager(@organisation)
    facilitator = create_facilitator(@event)

    [@account, manager].each do |account|
      sign_in_with_rack(account)
      get "/o/#{@organisation.slug}/events/stats"
      assert last_response.ok?
    end

    sign_in_with_rack(facilitator)
    get "/o/#{@organisation.slug}/events/stats"
    assert last_response.redirect?
    assert_includes last_response.location, "/o/#{@organisation.slug}"
  end

  test 'all event admins can email attendees, check people in and add or remove facilitators' do
    covers 'organisations/who-becomes-event-admin@459b2f', 'organisations/facilitator-listed-emailed-opt-in@29059a', 'organisations/table-email-attendees@b952f3', 'organisations/table-check-in@4b9c7e', 'organisations/table-add-remove-facilitators@c8f92a', 'events/facilitator-no-organisation-access@ec2446'
    covers_route 'GET /e/:slug/check_in_list'
    covers_route 'GET /e/:slug/check_in_toggle/:ticket_id'
    covers_route 'POST /e/:slug/event_facilitations/destroy'
    create_event(prices: [0])
    ticket = @event.tickets.create!(account: FactoryBot.create(:account), ticket_type: @event.ticket_types.first, payment_completed: true)
    facilitator = create_facilitator(@event)
    manager = add_event_manager(@organisation)
    facilitators_box = "[data-pagelet-url='/e/#{@event.slug}/event_facilitations']"

    { 'organisation admin' => @account, 'event manager' => manager, 'facilitator' => facilitator }.each_with_index do |(role, account), i|
      sign_in(account)

      visit "/pmails/new?event_id=#{@event.id}"
      assert page.has_field?('pmail_subject'), "mailer refused a #{role}"

      visit "/e/#{@event.slug}/check_in_list"
      find("#check-in-#{ticket.id}").click
      # The switch saves as it's flicked, and its box comes back with it on
      assert page.has_css?("#check-in-#{ticket.id}[checked]"), "check-in refused a #{role}"
      assert ticket.reload.checked_in
      ticket.set(checked_in: false)

      other = FactoryBot.create(:account, name: "Other Facilitator#{i}", has_signed_in: true)
      visit "/e/#{@event.slug}"
      within(facilitators_box) { find('.add-role-toggle').click }
      choose_in_lookup('event_facilitation_account_id', other.name)
      within(facilitators_box) { click_button 'Add event facilitator' }
      assert page.has_css?("#{facilitators_box} img[alt='#{other.name}']"), "adding a facilitator refused a #{role}"
      assert @event.event_facilitations.find_by(account: other)

      within(facilitators_box) do
        find('.remove-role-toggle').click
        select "#{other.name} (#{other.username})", from: 'account_id'
        click_button_and_confirm 'Remove event facilitator'
      end
      assert page.has_css? "#{facilitators_box} .add-role-toggle"
      assert page.has_no_css?("#{facilitators_box} img[alt='#{other.name}']"), "removing a facilitator refused a #{role}"
      refute @event.event_facilitations.find_by(account: other)
    end
  end

  test 'other event admins see attendee emails once the event allows all event admins to view them' do
    covers 'organisations/table-see-attendee-emails@ae1847', 'organisations/show-emails-lets-event-admins-see-emails@d27542'
    create_event(show_emails: false)
    facilitator = create_facilitator(@event)
    manager = add_event_manager(@organisation)
    assert Event.email_viewer?(@event, @account)
    assert Event.email_viewer?(@event, manager)
    refute Event.email_viewer?(@event, facilitator)

    @event.set(show_emails: true)
    assert Event.email_viewer?(@event.reload, facilitator)
  end

  test 'being set as the revenue sharer, organiser or coordinator makes you an event admin' do
    covers 'organisations/who-becomes-event-admin@459b2f'
    create_event
    sharer = FactoryBot.create(:account)
    organiser = FactoryBot.create(:account)
    coordinator = FactoryBot.create(:account)
    refute Event.admin?(@event, sharer)

    @event.set(revenue_sharer_id: sharer.id, organiser_id: organiser.id, coordinator_id: coordinator.id)
    @event.reload
    [sharer, organiser, coordinator].each { |account| assert Event.admin?(@event, account) }
  end

  test 'facilitators are listed on the event page, emailed about orders and waitlist registrations, offered as an opt-in and listed on the facilitators page once they have feedback' do
    covers 'organisations/facilitator-listed-emailed-opt-in@29059a'
    create_event(prices: [0], send_order_notifications: true, opt_in_facilitator: true)
    @event.event_facilitations.destroy_all
    facilitator = FactoryBot.create(:account, name: 'Fran Facilitator', has_signed_in: true)
    refute(@event.checkout_opt_ins.any? { |opt_in| opt_in[:name] == 'opt_in_facilitator' })
    @event.event_facilitations.create!(account: facilitator)
    @event.reload

    get "/e/#{@event.slug}"
    assert last_response.ok?
    assert_includes last_response.body, %(data-account-username="#{facilitator.username}")

    opt_in = @event.checkout_opt_ins.find { |o| o[:name] == 'opt_in_facilitator' }
    assert_equal 'Get email updates from Fran', opt_in[:label]

    attendee = FactoryBot.create(:account)
    order = @event.orders.create!(account: attendee, value: 0, currency: @event.currency, payment_completed: false)
    email = recorded_email { order.send_notification_without_delay }
    assert_equal [facilitator.email], email.recipients

    waitship = @event.waitships.create!(account: attendee)
    email = recorded_email { waitship.send_notification_without_delay }
    assert_equal [facilitator.email], email.recipients

    @event.set(start_time: 2.days.ago, end_time: 1.day.ago)
    @event.event_feedbacks.create!(account: attendee, rating: 5)
    EventFeedback.update_event_feedbacks_as_facilitator_details
    get '/facilitators'
    assert last_response.ok?
    assert_includes last_response.body, facilitator.username
  end
end
