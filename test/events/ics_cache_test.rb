require_relative '../test_config'

# The calendar feeds (.ics) are cached for everyone (cp), so a feed filtered by any param, wherever in the request the
# param came from, must never be the copy that's served as the whole feed, or as a feed with another filter
class EventIcsCacheTest < ActiveSupport::TestCase
  include Rack::Test::Methods

  STOCKHOLM = [[18.0, 59.3], [18.1, 59.4]].freeze
  # Somewhere no event is
  NOWHERE = [[-0.2, 51.4], [0.0, 51.6]].freeze

  def create_feed_events
    create_event(as: :harvest_event, name: 'Harvest Feast')
    create_event(as: :winter_event, name: 'Winter Gathering')
    [@harvest_event, @winter_event].each { |event| event.set(browsable: true) }
  end

  def organisation_feed
    "/o/#{@organisation.slug}/events.ics"
  end

  def feed_names(path, **params)
    get path, params
    listed_names
  end

  # The feed's events, by name: one over several days is listed as "<name> starts"
  def listed_names
    assert_equal 200, last_response.status
    Icalendar::Calendar.parse(last_response.body).sole.events.map { |event| event.summary.to_s.delete_suffix(' starts') }.sort
  end

  def tag_with_new(event, name)
    FactoryBot.create(:event_tag, name:).tap { |event_tag| event.event_tagships.create!(event_tag:) }
  end

  # For each set of params: cached first, its feed isn't the whole one, and the whole one is still served after it
  def assert_filters_keep_to_themselves(path, filters)
    filters.each do |params, names|
      Fragment.delete_all
      assert_equal names, feed_names(path, **params), "#{path} #{params}"
      assert_equal ['Harvest Feast', 'Winter Gathering'], feed_names(path), "#{path} after #{params}"
      assert_equal names, feed_names(path, **params), "#{path} #{params}, after the whole feed"
    end
  end

  test "a filter in a request's body doesn't change the feeds everyone else gets" do
    covers_route 'GET /o/:slug/events'
    covers_route 'GET /events'
    create_feed_events

    [organisation_feed, '/events.ics'].each do |path|
      post path, { _method: 'GET', q: 'zzznothing' }
      assert_empty listed_names, 'the search in the body was not used, so this tests nothing'
      clear_cookies
      assert_equal ['Harvest Feast', 'Winter Gathering'], feed_names(path)
    end
  end

  test "an organisation's feed filtered by any of its params is cached apart from the whole feed" do
    covers_route 'GET /o/:slug/events'
    create_feed_events
    harvest = ['Harvest Feast']
    activity = FactoryBot.create(:activity, organisation: @organisation)
    local_group = FactoryBot.create(:local_group, organisation: @organisation)
    carousel = FactoryBot.create(:carousel, organisation: @organisation)
    event_tag = tag_with_new(@harvest_event, 'course')
    @harvest_event.set(activity_id: activity.id, local_group_id: local_group.id, carousel_ids: [carousel.id], featured: true, monthly_donors_only: true,
                       has_recording: true, location: 'Online')

    assert_filters_keep_to_themselves(organisation_feed, {
                                        { q: 'harvest' } => harvest,
                                        { event_type: 'course' } => harvest,
                                        { event_tag_id: event_tag.id.to_s } => harvest,
                                        { activity_id: activity.id.to_s } => harvest,
                                        { local_group_id: local_group.id.to_s } => harvest,
                                        { carousel_ids: [carousel.id.to_s] } => harvest,
                                        { carousel_ids: ['featured'] } => harvest,
                                        { featured: '1' } => harvest,
                                        { featured_or_course: '1' } => harvest,
                                        { members_events: '1' } => harvest,
                                        { recordings: '1' } => harvest,
                                        { online: '1' } => harvest,
                                        { near: 'online' } => harvest,
                                        { in_person: '1' } => ['Winter Gathering']
                                      })
  end

  test "the site's feed filtered by any of its params is cached apart from the whole feed" do
    covers_route 'GET /events'
    create_feed_events
    harvest = ['Harvest Feast']
    winter = ['Winter Gathering']
    activity = FactoryBot.create(:activity, organisation: @organisation)
    local_group = FactoryBot.create(:local_group, organisation: @organisation)
    event_tag = tag_with_new(@harvest_event, 'dance')
    @harvest_event.set(activity_id: activity.id, local_group_id: local_group.id, has_image: true, location: 'Online')
    @winter_event.set(has_image: false)
    other_organisation = FactoryBot.create(:organisation)

    assert_filters_keep_to_themselves('/events.ics', {
                                        { q: 'harvest' } => harvest,
                                        { event_tag_id: event_tag.id.to_s } => harvest,
                                        { organisation_id: other_organisation.id.to_s } => [],
                                        { activity_id: activity.id.to_s } => harvest,
                                        { local_group_id: local_group.id.to_s } => harvest,
                                        { images: '1' } => harvest,
                                        { online: '1' } => harvest,
                                        { near: 'online' } => harvest,
                                        { in_person: '1' } => winter
                                      })

    @harvest_event.set(hidden_from_homepage: true)
    assert_filters_keep_to_themselves('/events.ics', { { home: '1' } => winter })
  end

  test 'a feed near a place is cached apart from the whole feed, and from the one a box of coordinates turns that off for' do
    create_feed_events
    [organisation_feed, '/events.ics'].each do |path|
      Location.stub(:bounds_for, NOWHERE) do
        assert_filters_keep_to_themselves(path, { { near: 'London' } => [] })
        %i[north south east west].each do |side|
          Fragment.delete_all
          assert_equal ['Harvest Feast', 'Winter Gathering'], feed_names(path, near: 'London', side => '1')
          assert_empty feed_names(path, near: 'London'), "#{path} near London after #{side}"
        end
      end
    end
  end

  test "a feed's order is kept to requests for that order" do
    create_feed_events
    @harvest_event.set(start_time: 10.days.from_now, end_time: 10.days.from_now + 1.hour, created_at: 2.days.ago)
    @winter_event.set(start_time: 20.days.from_now, end_time: 20.days.from_now + 1.hour, created_at: 1.day.ago)
    in_order = lambda do |**params|
      get organisation_feed, params
      Icalendar::Calendar.parse(last_response.body).sole.events.map { |event| event.summary.to_s.delete_suffix(' starts') }
    end
    assert_equal ['Winter Gathering', 'Harvest Feast'], in_order.call(order: 'created_at')
    assert_equal ['Harvest Feast', 'Winter Gathering'], in_order.call
  end

  test 'values that read alike but differ in kind each have their own copy' do
    create_feed_events
    values = ['a', ['a'], { '0' => 'a' }, '["a"]', '{"0"=>"a"}']
    values.each { |value| get organisation_feed, featured: value }
    assert_equal values.length, Fragment.and(key: /events\.ics/).count
  end

  test 'repeat requests get the cached copy, and params the feeds ignore store no more copies' do
    create_feed_events
    [organisation_feed, '/events.ics'].each do |path|
      Fragment.delete_all
      assert_equal ['Harvest Feast', 'Winter Gathering'], feed_names(path)
      assert_equal ['Harvest Feast'], feed_names(path, q: 'harvest')
      assert_equal 2, Fragment.count

      @harvest_event.set(name: 'Harvest Supper')
      assert_equal ['Harvest Feast', 'Winter Gathering'], feed_names(path)
      assert_equal ['Harvest Feast', 'Winter Gathering'], feed_names(path, utm_source: 'junk', from: '2030-01-01')
      assert_equal ['Harvest Feast'], feed_names(path, q: 'harvest', junk: '1')
      assert_equal 2, Fragment.count
      @harvest_event.set(name: 'Harvest Feast')
    end
  end

  test "event cards' tags link to the minimal listing only from a minimal listing, whichever was cached first" do
    covers_route 'GET /o/:slug/events'
    create_event
    link = "event_tag_id=#{tag_with_new(@event, 'dance').id}"
    listing = lambda do |**params|
      get "/o/#{@organisation.slug}/events", params, 'HTTP_X_REQUESTED_WITH' => 'XMLHttpRequest'
      assert_includes last_response.body, link
      last_response.body
    end
    assert_includes listing.call(minimal: 1), "#{link}&amp;minimal=1"
    refute_includes listing.call, "#{link}&amp;minimal=1"
    assert_includes listing.call(minimal: 1), "#{link}&amp;minimal=1"
  end
end
