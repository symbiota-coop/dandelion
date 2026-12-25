require_relative '../test_config'
require_relative '../helpers/organisations_helpers'

# Which of an event's fields each kind of event admin can set: its organisation, activity and local group, show_emails
# and featured, revenue sharing, the contribution to Dandelion, its gathering, and what forms can set at all
class EventFieldPermissionsTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include OrganisationsHelpers

  test 'organisation_id and account_id cannot be reassigned on update' do
    create_event(prices: [0])
    assert_cannot_reassign_organisation_or_account(@event)
  end

  test 'activity and local group must belong to the event organisation' do
    create_event
    other_org = FactoryBot.create(:organisation)
    foreign_activity = FactoryBot.create(:activity, organisation: other_org)
    foreign_local_group = FactoryBot.create(:local_group, organisation: other_org)

    @event.activity = foreign_activity
    @event.last_saved_by = @account
    refute @event.valid?
    assert_includes @event.errors[:activity], 'must belong to this organisation'

    @event.reload
    @event.local_group = foreign_local_group
    @event.last_saved_by = @account
    refute @event.valid?
    assert_includes @event.errors[:local_group], 'must belong to this organisation'
  end

  test 'event facilitator cannot assign an activity they do not admin' do
    covers 'events/facilitator-no-organisation-access@ec2446'
    create_full_event_hierarchy
    other_activity = FactoryBot.create(:activity, organisation: @organisation)
    facilitator = FactoryBot.create(:account)
    @event.event_facilitations.create!(account: facilitator)

    @event.activity = other_activity
    @event.last_saved_by = facilitator
    refute @event.valid?
    assert_includes @event.errors[:activity], "- you don't have permission to create events for this activity"
  end

  test 'event facilitator cannot bulk update other activity events' do
    covers 'events/facilitator-no-organisation-access@ec2446'
    create_full_event_hierarchy
    other = FactoryBot.create(:event, organisation: @organisation, activity: @activity, name: 'Keep me')
    facilitator = FactoryBot.create(:account)
    @event.event_facilitations.create!(account: facilitator)

    refute @event.can_bulk_update_activity_events?(facilitator)

    @event.name = 'Overwrite'
    @event.update_activity_events = '1'
    @event.last_saved_by = facilitator
    refute @event.valid?
    assert_includes @event.errors[:update_activity_events], "- you don't have permission to update all events in this activity"

    @event.update_activity_events = nil
    assert @event.save
    @event.update_activity_events = '1'
    @event.bulk_update_activity_events_without_delay
    assert_equal 'Keep me', other.reload.name
  end

  test 'event facilitator cannot enable show_emails or featured' do
    covers 'organisations/table-feature-events-show-emails@6842a0'
    create_event(prices: [0], show_emails: false, featured: false)
    facilitator = FactoryBot.create(:account)
    @event.event_facilitations.create!(account: facilitator)

    sign_in_with_rack(facilitator)
    [
      { show_emails: '1', featured: '1' },
      { show_emails: '1', featured: '1', last_saved_by_id: @account.id },
      { show_emails: '1', featured: '1', duplicate: '1' },
      { show_emails: '1', featured: '1', last_saved_by_id: @account.id, duplicate: '1' }
    ].each do |event_params|
      # mass_assigning drops last_saved_by_id and duplicate, so they can't get round the check
      post "/e/#{@event.slug}/edit", event: event_params
      refute last_response.redirect?
      @event.reload
      refute @event.show_emails, "show_emails changed for #{event_params.keys}"
      refute @event.featured, "featured changed for #{event_params.keys}"
    end
  end

  test 'event facilitator cannot change revenue share fields' do
    covers 'events/facilitator-no-organisation-access@ec2446', 'organisations/table-change-revenue-sharer@a04837', 'organisations/revenue-fields-activity-local-group-admins@2eb0aa'
    create_organisation(stripe_client_id: 'ca_test')
    create_event(prices: [0])
    facilitator = FactoryBot.create(:account)
    @event.event_facilitations.create!(account: facilitator)
    facilitator.organisationships.create!(
      organisation: @organisation,
      stripe_connect_json: { 'stripe_user_id' => 'acct_facilitator' }.to_json
    )

    sign_in_with_rack(facilitator)
    hijack = {
      organiser_id: '',
      revenue_sharer_id: facilitator.id.to_s,
      revenue_share_to_revenue_sharer: '100',
      profit_share_to_organiser: '50',
      stripe_revenue_adjustment: '20'
    }
    [
      hijack,
      hijack.merge(last_saved_by_id: @account.id),
      hijack.merge(duplicate: '1'),
      hijack.merge(last_saved_by_id: @account.id, duplicate: '1')
    ].each do |event_params|
      # mass_assigning drops last_saved_by_id and duplicate, so they can't get round the check
      post "/e/#{@event.slug}/edit", event: event_params
      refute last_response.redirect?
      @event.reload
      assert_nil @event.revenue_sharer_id, "revenue_sharer set for #{event_params.keys}"
      assert_equal 0, @event.revenue_share_to_revenue_sharer
      assert_equal 0, @event.profit_share_to_organiser
      assert_equal 0, @event.stripe_revenue_adjustment
    end
  end

  test 'event facilitators see the revenue share fields disabled, and can still save the event' do
    create_organisation(stripe_client_id: 'ca_test')
    create_event(prices: [0])
    facilitator = FactoryBot.create(:account)
    @event.event_facilitations.create!(account: facilitator)

    sign_in(facilitator)
    visit "/e/#{@event.slug}/edit"
    click_link 'Revenue'
    assert page.has_field? 'event_profit_share_to_organiser', disabled: true
    assert page.has_field? 'event_revenue_sharer_id', disabled: true, visible: :all
    click_link 'Basics'
    fill_in 'Event title*', with: 'Still editable'
    click_button 'Update event'

    assert page.has_content? 'The event was saved'
    assert_equal 'Still editable', @event.reload.name
  end

  test 'organisation admin can change revenue share fields' do
    covers 'organisations/table-change-revenue-sharer@a04837'
    create_organisation(stripe_client_id: 'ca_test')
    create_event(prices: [0])
    sharer = FactoryBot.create(:account, name: 'Sasha Sharer', has_signed_in: true)
    sharer.organisationships.create!(
      organisation: @organisation,
      stripe_connect_json: { 'stripe_user_id' => 'acct_sharer' }.to_json
    )

    sign_in(@account)
    visit "/e/#{@event.slug}/edit"
    click_link 'Revenue'
    choose_in_lookup('event_revenue_sharer_id', sharer.name)
    fill_in 'event_revenue_share_to_revenue_sharer', with: '100'
    # An event has an organiser or a revenue sharer, not both
    click_link 'Basics'
    find('#event_organiser_id + .select2 .select2-selection__clear').click
    click_button 'Update event'

    assert page.has_content? 'The event was saved'
    @event.reload
    assert_equal sharer.id, @event.revenue_sharer_id
    assert_equal 100, @event.revenue_share_to_revenue_sharer
    assert_nil @event.organiser_id
  end

  test 'non-revenue-admin cannot set a revenue sharer on create' do
    create_organisation(stripe_client_id: 'ca_test', allow_event_submissions: true)
    submitter = FactoryBot.create(:account)
    submitter.organisationships.create!(
      organisation: @organisation,
      stripe_connect_json: { 'stripe_user_id' => 'acct_submitter' }.to_json
    )

    event = Event.new(
      name: 'Submitted',
      start_time: 1.month.from_now,
      end_time: 1.month.from_now + 1.day,
      location: 'Online',
      currency: 'GBP',
      organisation: @organisation,
      account: submitter,
      last_saved_by: submitter,
      revenue_sharer: submitter,
      revenue_share_to_revenue_sharer: 100
    )
    refute event.save
    assert_includes event.errors[:revenue_sharer], '- you cannot change this setting'
    assert_includes event.errors[:revenue_share_to_revenue_sharer], '- you cannot change this setting'

    event.revenue_sharer = nil
    event.revenue_share_to_revenue_sharer = nil
    assert event.save, event.errors.full_messages.join(', ')
    assert_equal submitter.id, event.organiser_id
  end

  test 'organisation admin can enable show_emails and featured' do
    covers 'organisations/table-feature-events-show-emails@6842a0'
    create_event(prices: [0], show_emails: false, featured: false)

    sign_in(@account)
    visit "/e/#{@event.slug}/edit"
    find('label[for="event_featured"]').click
    click_link 'Everything else'
    find('label[for="event_show_emails"]').click
    click_button 'Update event'

    assert page.has_content? 'The event was saved'
    @event.reload
    assert @event.show_emails
    assert @event.featured
    assert_equal @account.id, @event.last_saved_by_id
  end

  test 'org event manager can assign an activity and bulk update its events' do
    create_full_event_hierarchy
    manager = add_event_manager(@organisation)
    other_activity = FactoryBot.create(:activity, organisation: @organisation)
    other = FactoryBot.create(:event, organisation: @organisation, activity: other_activity, name: 'Old name')

    @event.activity = other_activity
    @event.last_saved_by = manager
    assert @event.valid?, @event.errors.full_messages.join(', ')
    assert @event.can_bulk_update_activity_events?(manager)

    @event.name = 'Manager copy'
    @event.update_activity_events = '1'
    assert @event.save
    @event.bulk_update_activity_events_without_delay
    assert_equal 'Manager copy', other.reload.name
  end

  test 'activity admin can bulk update future activity events' do
    create_full_event_hierarchy
    other = FactoryBot.create(:event, organisation: @organisation, activity: @activity, name: 'Old name', extra_info_for_ticket_email: 'old zoom')

    assert @event.can_bulk_update_activity_events?(@account)

    @event.name = 'Shared title'
    @event.extra_info_for_ticket_email = 'new zoom'
    @event.update_activity_events = '1'
    @event.last_saved_by = @account
    assert @event.save
    @event.bulk_update_activity_events_without_delay

    other.reload
    assert_equal 'Shared title', other.name
    assert_equal 'new zoom', other.extra_info_for_ticket_email
  end

  test 'event admins cannot set the contribution to Dandelion' do
    create_event(prices: [0])
    sign_in_with_rack(@account)

    [{ fixed_contribution_gbp: '-1000' }, { cap_gbp: '-1000' }].each do |event_params|
      error = assert_raises(RuntimeError) { post "/e/#{@event.slug}/edit", event: event_params }
      assert_match(/are protected/, error.message)
    end
    @event.reload
    assert_nil @event.fixed_contribution_gbp
    assert_nil @event.cap_gbp

    @event.cap_gbp = -1
    @event.fixed_contribution_gbp = -1
    refute @event.valid?
    assert @event.errors[:cap_gbp].any?
    assert @event.errors[:fixed_contribution_gbp].any?
  end

  test 'event admins cannot stop checkout donations going to Dandelion' do
    covers_route 'POST /events/new'
    create_event(prices: [0])
    sign_in_with_rack(@account)

    [:new, :edit].each do |action|
      path = action == :new ? '/events/new' : "/e/#{@event.slug}/edit"
      error = assert_raises(RuntimeError) { post path, event: { donations_to_organisation: '1' } }
      assert_match(/are protected/, error.message)
    end
    refute @event.reload.donations_to_organisation?
  end

  test 'atproto_uri is protected from mass assignment' do
    assert_includes Event.protected_attributes, 'atproto_uri'
  end

  test 'protected_attributes list only keys that form_attributes would let through' do
    Mongoid.models.select { |model| model.respond_to?(:protected_attributes) }.each do |model|
      already_dropped = model.protected_attributes.map(&:to_s) - model.form_attributes
      assert_empty already_dropped, "#{model.name}.protected_attributes lists keys mass_assigning already drops"
    end
  end

  test 'mass_assigning keeps only form attributes, not setters Mongoid and Dragonfly generate' do
    params = {
      'name' => 'Event', 'tag_names' => 'a,b', 'update_tag_names' => 'true', 'update_activity_events' => '1',
      'activity_id' => 'x', 'image' => 'file', 'remove_image' => '1',
      'organisation_id' => 'x', 'ticket_type_ids' => ['x'], 'tickets' => ['x'], 'deleted_at' => 'x', 'created_at' => 'x',
      'image_uid' => 'x', 'retained_image' => 'x', 'image_width_unmagic' => 'x', 'prevent_order_refunds' => '1'
    }

    assigned = Dandelion::App.new!.mass_assigning(params, Event)

    assert_equal %w[activity_id image name remove_image tag_names update_activity_events update_tag_names], assigned.keys.sort
  end

  test 'an unknown currency is escaped in the checkout total, not run as HTML' do
    app = Dandelion::App.new!
    app.instance_variable_set(:@event, Event.new(currency: '<img src=x onerror=alert(1)>'))

    html = app.currency_input_row(label: 'Total', field_name: 'totalDisplay', field_id: 'totalDisplay', value: '0.00')

    assert_includes html, '&lt;img src=x onerror=alert(1)&gt;'
    refute_includes html, '<img'
  end

  test 'atproto client is only returned for calendar event records' do
    create_event
    @organisation.set(atproto_handle: 'org.bsky.social', atproto_app_password: 'password', atproto_did: 'did:plc:org')
    @event.atproto_uri = "at://did:plc:org/#{Event::ATPROTO_COLLECTION}/abc"
    assert @event.atproto_client_for_record
    @event.atproto_uri = 'at://did:plc:org/app.bsky.feed.post/abc'
    assert_nil @event.atproto_client_for_record
  end

  test 'event managers can feature events, change who can see emails and change the revenue sharer and profit shares' do
    covers 'organisations/table-feature-events-show-emails@6842a0', 'organisations/table-change-revenue-sharer@a04837'
    create_event(prices: [0], show_emails: false, featured: false)
    # Revenue sharing, and its tab, comes with Stripe
    @organisation.set(stripe_client_id: 'ca_test')
    manager = add_event_manager(@organisation)
    sharer = connected_account(@organisation)
    sharer.set(name: 'Sasha Sharer', has_signed_in: true)

    sign_in(manager)
    visit "/e/#{@event.slug}/edit"
    find('label[for="event_featured"]').click
    click_link 'Everything else'
    find('label[for="event_show_emails"]').click
    click_link 'Revenue'
    choose_in_lookup('event_revenue_sharer_id', sharer.name)
    fill_in 'event_revenue_share_to_revenue_sharer', with: '50'
    click_button 'Update event'

    assert page.has_content? 'The event was saved'
    @event.reload
    assert @event.show_emails
    assert @event.featured
    assert_equal sharer.id, @event.revenue_sharer_id
    assert_equal 50, @event.revenue_share_to_revenue_sharer

    visit "/e/#{@event.slug}/edit"
    click_link 'Revenue'
    find('#event_revenue_sharer_id + .select2 .select2-selection__clear').click
    fill_in 'event_profit_share_to_organiser', with: '10'
    click_button 'Update event'
    assert page.has_content? 'The event was saved'
    assert_equal 10, @event.reload.profit_share_to_organiser
  end

  test 'activity and local group admins can change the revenue sharer, split and profit shares' do
    covers 'organisations/revenue-fields-activity-local-group-admins@2eb0aa'
    create_full_event_hierarchy
    activity_admin = FactoryBot.create(:account)
    @activity.activityships.create!(account: activity_admin, admin: true, unsubscribed: false)
    local_group_admin = FactoryBot.create(:account)
    @local_group.local_groupships.create!(account: local_group_admin, admin: true, unsubscribed: false)

    [activity_admin, local_group_admin].each do |account|
      event = Event.find(@event.id)
      event.last_saved_by = account
      event.revenue_sharer = connected_account(@organisation)
      event.revenue_share_to_revenue_sharer = 50
      assert event.save, event.errors.full_messages.join(', ')

      event.last_saved_by = account
      event.revenue_sharer = nil
      event.profit_share_to_organiser = 10
      assert event.save, event.errors.full_messages.join(', ')
    end
  end

  test 'other event admins cannot change the revenue sharer, split or profit shares' do
    covers 'organisations/table-change-revenue-sharer@a04837', 'organisations/revenue-fields-activity-local-group-admins@2eb0aa'
    create_event
    cohost = FactoryBot.create(:organisation)
    @event.cohostships.create!(organisation: cohost)
    creator = FactoryBot.create(:account)
    organiser = FactoryBot.create(:account)
    coordinator = FactoryBot.create(:account)
    sharer = connected_account(@organisation)
    @event.set(account_id: creator.id, coordinator_id: coordinator.id)

    { 'creator' => creator, 'organiser' => organiser, 'coordinator' => coordinator, 'revenue sharer' => sharer, 'co-host admin' => cohost.account }.each do |role, account|
      @event.set(organiser_id: (role == 'revenue sharer' ? nil : organiser.id), revenue_sharer_id: (role == 'revenue sharer' ? sharer.id : nil))
      event = Event.find(@event.id)
      assert Event.admin?(event, account), "#{role} is not an event admin"

      event.last_saved_by = account
      if role == 'revenue sharer'
        event.revenue_share_to_revenue_sharer = 100
        refute event.valid?
        assert_includes event.errors[:revenue_share_to_revenue_sharer], '- you cannot change this setting', role
      else
        event.organiser = nil
        event.revenue_sharer = connected_account(@organisation)
        event.revenue_share_to_revenue_sharer = 50
        refute event.valid?
        assert_includes event.errors[:revenue_sharer], '- you cannot change this setting', role
      end

      event = Event.find(@event.id)
      event.last_saved_by = account
      event.profit_share_to_coordinator = 10
      refute event.valid?
      assert_includes event.errors[:profit_share_to_coordinator], '- you cannot change this setting', role
    end
  end

  test 'an event admin who cannot see attendee emails cannot link the event to a gathering they admin' do
    covers 'gatherings/link-gathering-email-viewers@a35f78'
    create_event(show_emails: false)
    facilitator = create_facilitator(@event)
    gathering = FactoryBot.create(:gathering, account: facilitator)
    @event.gathering = gathering
    @event.last_saved_by = facilitator
    refute @event.valid?
    assert_includes @event.errors[:gathering], "- you don't have permission to add attendees to this gathering"

    # Once the organisation lets event admins see emails, they can
    @event.set(show_emails: true)
    assert @event.valid?, @event.errors.full_messages.join(', ')
  end

  test 'a new event cannot turn on show_emails to link a gathering' do
    covers 'gatherings/link-gathering-email-viewers@a35f78'
    create_organisation(allow_event_submissions: true)
    submitter = FactoryBot.create(:account)
    gathering = FactoryBot.create(:gathering, account: submitter)
    event = FactoryBot.build(:event, organisation: @organisation, account: submitter, last_saved_by: submitter, show_emails: true, gathering: gathering)
    refute event.valid?
    assert_includes event.errors[:gathering], "- you don't have permission to add attendees to this gathering"
  end

  test 'organisation and cohost admins can link an event to a gathering they admin' do
    covers 'gatherings/link-gathering-email-viewers@a35f78'
    create_organisation
    gathering = FactoryBot.create(:gathering, account: @account)
    event = FactoryBot.build(:event, organisation: @organisation, account: @account, show_emails: false, gathering: gathering)
    assert event.valid?, event.errors.full_messages.join(', ')

    create_event(show_emails: false)
    @event.gathering = gathering
    @event.last_saved_by = @account
    assert @event.valid?, @event.errors.full_messages.join(', ')

    # And so can an event manager of a cohost
    cohost = FactoryBot.create(:organisation)
    manager = add_event_manager(cohost)
    @event.cohostships.create!(organisation: cohost)
    @event.gathering = FactoryBot.create(:gathering, account: manager)
    @event.last_saved_by = manager
    assert @event.valid?, @event.errors.full_messages.join(', ')
  end

  test 'an event admin who cannot see attendee emails cannot link a gathering by posting its id' do
    covers_route 'POST /e/:slug/edit'
    covers 'gatherings/link-gathering-email-viewers@a35f78'
    create_event(prices: [0], show_emails: false)
    facilitator = create_facilitator(@event)
    gathering = FactoryBot.create(:gathering, account: facilitator)

    sign_in_with_rack(facilitator)
    post "/e/#{@event.slug}/edit", event: { gathering_id: gathering.id }
    refute last_response.redirect?
    assert_nil @event.reload.gathering_id
  end

  test 'only event admins who can see attendee emails are offered the gathering field' do
    covers 'gatherings/link-gathering-email-viewers@a35f78'
    create_event(prices: [0], show_emails: false)
    facilitator = create_facilitator(@event)
    FactoryBot.create(:gathering, account: facilitator, name: 'Facilitator Gathering')
    FactoryBot.create(:gathering, account: @account, name: 'Admin Gathering')

    sign_in(facilitator)
    visit "/e/#{@event.slug}/edit"
    click_link 'Everything else'
    assert page.has_field? 'event_slug'
    assert page.has_no_field? 'event_gathering_id'

    sign_in(@account)
    visit "/e/#{@event.slug}/edit"
    click_link 'Everything else'
    assert page.has_select? 'event_gathering_id', with_options: ['Admin Gathering']
  end
end
