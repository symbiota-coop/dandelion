require_relative '../test_config'

# Event listings, cards, embeds and stats, and the queries they run
class EventListingsTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods

  # An event of a stripe-connected organisation with a coordinator, facilitator, tag, a checked-in ticket, donation,
  # charge, rpayment and feedback, for the stats table and CSV
  def create_stats_event(as)
    create_organisation unless @organisation
    @organisation.set(stripe_client_id: 'ca_test')
    attendee = Account.find_by(name: 'Ada Lovelace') || FactoryBot.create(:account, name: 'Ada Lovelace')
    coordinator = Account.find_by(name: 'Coco Ordinator') || FactoryBot.create(:account, name: 'Coco Ordinator')
    facilitator = Account.find_by(name: 'Fay Cilitator') || FactoryBot.create(:account, name: 'Fay Cilitator')
    tag = EventTag.find_by(name: 'wellbeing') || FactoryBot.create(:event_tag, name: 'wellbeing')
    event = create_event(prices: [10], as: as, coordinator: coordinator, facebook_event_url: 'https://www.facebook.com/events/1')
    event.event_facilitations.create!(account: facilitator)
    event.event_tagships.create!(event_tag: tag)
    order = event.orders.create!(account: attendee, currency: 'GBP', value: 10, payment_completed: true, payment_intent: "pi_#{as}")
    event.tickets.create!(account: attendee, order: order, ticket_type: event.ticket_types.first, payment_completed: true, checked_in: true)
    event.donations.create!(account: attendee, order: order, amount: 5, payment_completed: true)
    @organisation.stripe_charges.create!(event: event, order: order, amount: 1500, currency: 'GBP', balance_float: 15, fees_float: 0.5, de_donation_revenue: 5)
    event.rpayments.create!(account: @account, amount: 1, currency: 'GBP', role: 'organiser')
    event.event_feedbacks.create!(account: attendee, rating: 4)
    event
  end

  test 'upcoming events on the home page show whether each is starred, with the page' do
    create_event(as: :starred_event)
    create_event(as: :unstarred_event)
    @unstarred_event.tickets.create!(account: @account, ticket_type: FactoryBot.create(:ticket_type, event: @unstarred_event), payment_completed: true)
    @starred_event.event_stars.create!(account: @account)

    sign_in_with_rack(@account)
    get '/'
    assert_includes last_response.body, %(href="/e/#{@starred_event.slug}/unstar")
    assert_includes last_response.body, %(href="/e/#{@unstarred_event.slug}/do_star")
  end

  test 'trending ranks events by their paid orders in the last week, then the soonest of the rest' do
    create_event(as: :quiet_soon, start_time: 2.days.from_now, end_time: 3.days.from_now)
    create_event(as: :quiet_later, start_time: 5.days.from_now, end_time: 6.days.from_now)
    create_event(as: :busy, start_time: 10.days.from_now, end_time: 11.days.from_now)
    create_event(as: :busier, start_time: 20.days.from_now, end_time: 21.days.from_now)
    # trending only ranks events that could be on the homepage
    [@quiet_soon, @quiet_later, @busy, @busier].each { |event| event.set(browsable: true, has_image: true, hidden_from_homepage: false) }
    [@busy, @busier, @busier].each do |event|
      Order.create!(event: event, account: FactoryBot.create(:account), value: 10, payment_completed: true, currency: 'GBP')
    end
    Order.create!(event: @quiet_later, account: FactoryBot.create(:account), value: 10, payment_completed: true, currency: 'GBP').set(created_at: 2.weeks.ago)
    Order.create!(event: @quiet_soon, account: FactoryBot.create(:account), value: 10, payment_completed: false, currency: 'GBP')
    events = Event.and(:id.in => [@quiet_soon.id, @quiet_later.id, @busy.id, @busier.id])

    assert_equal [@busier.id, @busy.id, @quiet_soon.id, @quiet_later.id], events.trending.map(&:id)
    assert_equal [@busier.id, @busy.id, @quiet_soon.id], events.trending(limit: 3).map(&:id)

    @quiet_later.set(trending: true)
    assert_equal [@quiet_later.id, @busier.id], events.trending(limit: 2).map(&:id)
  end

  test 'EventIds pages through events in the given order, loading only the page' do
    events = 5.times.map { |i| create_event(as: :"event#{i}") }
    ids = EventIds.new([events[3], events[0], events[4], events[1], events[2]].map(&:id))

    page = ids.paginate(page: 2, per_page: 2)
    assert_equal [events[4], events[1]], page.to_a
    assert_equal 5, page.total_entries
    assert_equal 3, page.total_pages
  end

  test 'event cards read tags and cohosts from the joins with_key_includes preloads, without querying' do
    create_event
    cohost = FactoryBot.create(:organisation)
    @event.cohostships.create!(organisation: cohost)
    tag = FactoryBot.create(:event_tag)
    @event.event_tagships.create!(event_tag: tag)

    preloaded = Event.and(id: @event.id).with_key_includes.first
    commands = mongo_commands_during do
      assert_equal [tag], preloaded.event_tagships.map(&:event_tag)
      assert_equal [cohost], preloaded.cohostships.map(&:organisation)
      preloaded.image_source(cohost)
    end
    assert_empty commands
  end

  test 'events stats CSV reads every event with the same queries, however many events there are' do
    create_stats_event(:event1)
    sign_in_with_rack(@account)
    one_event_commands = mongo_commands_during { get "/o/#{@organisation.slug}/events/stats.csv", from: Time.zone.today.to_s }.size
    body = last_response.body
    row = CSV.parse(body, headers: true).first
    assert_equal 'Coco Ordinator', row['coordinator']
    assert_includes row['facilitators'], 'Fay Cilitator'
    assert_equal 'wellbeing', row['tags']
    assert_equal '1/1', row['checked_in']
    assert_equal '£10, £10', row['ticket_revenue']
    assert_equal '£15 from 1 order', row['revenue_reported_by_dandelion']
    assert_equal '£15 from 1 charge', row['revenue_reported_by_stripe']
    assert_equal '1 response, (100%), 4.0', row['feedback']
    assert_equal 'https://www.facebook.com/events/1', row['facebook_event']

    create_stats_event(:event2)
    create_stats_event(:event3)
    three_event_commands = mongo_commands_during { get "/o/#{@organisation.slug}/events/stats.csv", from: Time.zone.today.to_s }.size
    body = last_response.body
    assert_equal 3, CSV.parse(body, headers: true).size
    assert_equal one_event_commands, three_event_commands
  end

  test "events stats CSV splits an order's credit with a revenue sharer with the same queries, however many events there are" do
    sharer = FactoryBot.create(:account, name: 'Rev Sharer')
    share_revenue = lambda do |event|
      event.set(revenue_sharer_id: sharer.id, revenue_share_to_revenue_sharer: 50)
      event.tickets.each { |ticket| ticket.set(organisation_revenue_share: 0.5) }
      event.orders.each { |order| order.set(revenue_sharer_id: sharer.id, organisation_revenue_share: 0.5, credit_applied: 3) }
    end
    share_revenue.call(create_stats_event(:event1))
    sign_in_with_rack(@account)
    one_event_commands = mongo_commands_during { get "/o/#{@organisation.slug}/events/stats.csv", from: Time.zone.today.to_s }.size
    body = last_response.body
    # £5 of the £10 tickets, less the sharer's part of the £3 credit: £3 × (£10 / £15) × 0.5 = £1
    # Then what Stripe reports: nothing, as the charge has no application fee to split it by
    assert_equal '£4, £0', CSV.parse(body, headers: true).first['ticket_revenue_to_revenue_sharer']

    share_revenue.call(create_stats_event(:event2))
    share_revenue.call(create_stats_event(:event3))
    three_event_commands = mongo_commands_during { get "/o/#{@organisation.slug}/events/stats.csv", from: Time.zone.today.to_s }.size
    body = last_response.body
    assert_equal 3, CSV.parse(body, headers: true).size
    assert_equal one_event_commands, three_event_commands
  end

  test 'events stats page loads its table in a request of its own, which renders every row with the same queries however many events there are' do
    create_stats_event(:event1)
    # Every row shows the coordinator's avatar, whose url's Dragonfly job is found once for the table. Stored, and its
    # thumbnail's job recorded, directly, as an earlier upload and page view would have left them, so the test needs no
    # image processing
    coordinator = @event1.coordinator
    coordinator.set(image_uid: Dragonfly.app.store(File.binread('app/assets/images/test-event.jpg')))
    DragonflyJob.create!(signature: coordinator.image.thumb('400x400#').signature, uid: Dragonfly.app.store(File.binread('app/assets/images/test-event.jpg')))
    sign_in_with_rack(@account)
    one_event_page_commands = mongo_commands_during { get "/o/#{@organisation.slug}/events/stats", from: Time.zone.today.to_s }.size
    page = last_response.body
    assert_includes page, %(data-pagelet-url="/o/#{@organisation.slug}/events/stats?from=#{Rack::Utils.escape(Time.zone.today.to_s)}&amp;table=1")
    refute_includes page, '1/1 tickets sold'
    one_event_commands = mongo_commands_during { get "/o/#{@organisation.slug}/events/stats", from: Time.zone.today.to_s, table: 1 }.size
    body = last_response.body
    assert_includes body, 'Coco Ordinator'
    assert_includes body, 'Fay Cilitator'
    assert_includes body, 'wellbeing'
    assert_includes body, '1/1 tickets sold'
    assert_includes body, '1 order</a>'
    assert_includes body, '1 response'
    refute_includes body, 'data-pagelet-url'

    create_stats_event(:event2)
    create_stats_event(:event3)
    three_event_page_commands = mongo_commands_during { get "/o/#{@organisation.slug}/events/stats", from: Time.zone.today.to_s }.size
    assert_equal one_event_page_commands, three_event_page_commands
    three_event_commands = mongo_commands_during { get "/o/#{@organisation.slug}/events/stats", from: Time.zone.today.to_s, table: 1 }.size
    body = last_response.body
    assert_equal 3, body.scan('1 response').size
    assert_equal one_event_commands, three_event_commands
  end

  test 'signed-out visitors start the events map by interacting with the page' do
    visit '/events'
    assert page.has_css?('a[rel=nofollow][aria-label="Map view"]')
    visit '/events?display=map'
    assert page.has_css?('#map-start', text: 'Click to view map')
    assert page.has_no_css?('#map-canvas', visible: true)
    # Stands in for Google Maps, which bills each map load
    execute_script 'DandelionMap.initializeMap = function () { window.mapStarted = true }'
    find('#map-start').hover
    assert page.has_css?('#map-canvas', visible: true)
    assert page.has_no_css?('#map-start')
    assert evaluate_script('window.mapStarted')
  end

  test "event stats lists all of an organisation's events, including secret and locked ones" do
    covers 'events/event-stats-all-events@6626d6'
    create_event(as: :event1, name: 'Open stats event', prices: [0])
    create_event(as: :event2, name: 'Secret stats event', prices: [0], secret: true)
    create_event(as: :event3, name: 'Locked stats event', prices: [0], locked: true)
    sign_in_with_rack(@account)

    get "/o/#{@organisation.slug}/events/stats", from: Time.zone.today.to_s, table: 1
    assert_equal 200, last_response.status
    ['Open stats event', 'Secret stats event', 'Locked stats event'].each { |name| assert_includes last_response.body, name }

    get "/o/#{@organisation.slug}/events/stats.csv", from: Time.zone.today.to_s
    assert_equal ['Locked stats event', 'Open stats event', 'Secret stats event'], CSV.parse(last_response.body, headers: true).map { |row| row['name'] }.sort
  end

  test 'event stats and their CSV show at most a year of events from the start date' do
    covers 'events/event-stats-one-year@0fbd1d'
    from = Time.zone.today
    starting = ->(date) { { start_time: date.in_time_zone + 10.hours, end_time: date.in_time_zone + 12.hours } }
    create_event(as: :event1, name: 'Within the year', prices: [0], **starting.call(from + 11.months))
    create_event(as: :event2, name: 'After the year', prices: [0], **starting.call(from + 13.months))
    sign_in_with_rack(@account)
    path = "/o/#{@organisation.slug}/events/stats"
    csv_names = ->(params) { get "#{path}.csv", params; CSV.parse(last_response.body, headers: true).map { |row| row['name'] } }

    [{}, { to: (from + 2.years).to_s }].each do |to|
      get path, { from: from.to_s, table: 1 }.merge(to)
      assert_equal 200, last_response.status
      assert_includes last_response.body, 'Within the year'
      refute_includes last_response.body, 'After the year'
      assert_equal ['Within the year'], csv_names.call({ from: from.to_s }.merge(to))
    end

    get path, from: from.to_s, to: (from + 2.years).to_s
    assert_includes last_response.body, %(value="#{(from + 1.year - 1.day).to_fs(:db_local)}")
    assert_equal [], csv_names.call(from: from.to_s, to: (from + 1.month).to_s)
    assert_equal ['After the year'], csv_names.call(from: (from + 12.months).to_s)
  end

  test 'embed listing parameters hide the featured title, search, view options, listings and later carousels' do
    covers 'events/embed-listing-params@d85f53'
    create_event(name: 'Featured embed event', prices: [0])
    @event.set(featured: true, has_image: true)
    carousel1 = @organisation.carousels.create!(name: 'First carousel')
    carousel2 = @organisation.carousels.create!(name: 'Second carousel')

    get "/o/#{@organisation.slug}/events", minimal: 1
    assert_includes last_response.body, 'id="events-search-near"'
    assert_includes last_response.body, 'aria-label="View as"'
    assert_includes last_response.body, "carousels/featured?hide_featured_title=\""
    assert_includes last_response.body, "id=\"carousel-#{carousel1.id}\""
    assert_includes last_response.body, "id=\"carousel-#{carousel2.id}\""
    get "/o/#{@organisation.slug}/carousels/featured"
    assert_includes last_response.body, '<h2 class="text-center">Featured</h2>'
    xhr_get "/o/#{@organisation.slug}/events", minimal: 1
    assert_includes last_response.body, 'Featured embed event'

    get "/o/#{@organisation.slug}/events", minimal: 1, hide_featured_title: 1, no_search: 1, first_carousel_only: 1
    refute_includes last_response.body, 'id="events-search-near"'
    assert_includes last_response.body, 'aria-label="View as"'
    assert_includes last_response.body, 'carousels/featured?hide_featured_title=1'
    assert_includes last_response.body, "id=\"carousel-#{carousel1.id}\""
    refute_includes last_response.body, "id=\"carousel-#{carousel2.id}\""
    get "/o/#{@organisation.slug}/carousels/featured", hide_featured_title: 1
    assert_includes last_response.body, 'snap-carousel-item'
    refute_includes last_response.body, '<h2 class="text-center">Featured</h2>'

    get "/o/#{@organisation.slug}/events", minimal: 1, no_search: 1, no_view_options: 1
    refute_includes last_response.body, 'id="events-search-near"'
    refute_includes last_response.body, 'aria-label="View as"'

    xhr_get "/o/#{@organisation.slug}/events", minimal: 1, no_listings: 1
    assert_equal 200, last_response.status
    refute_includes last_response.body, 'Featured embed event'
  end

  test 'embed listings with recordings=1 show past events with a recording, most recent first, and past=1 all past events' do
    covers 'events/embed-recordings-param@50657a', 'events/embed-past-param@02bb96'
    create_event(as: :event1, name: 'Older recorded event', prices: [0], start_time: 10.days.ago, end_time: 10.days.ago + 2.hours, extra_info_for_recording_email: '<p>Recording</p>')
    create_event(as: :event2, name: 'Newer recorded event', prices: [0], start_time: 3.days.ago, end_time: 3.days.ago + 2.hours, extra_info_for_recording_email: '<p>Recording</p>')
    create_event(as: :event3, name: 'Unrecorded past event', prices: [0], start_time: 5.days.ago, end_time: 5.days.ago + 2.hours)
    create_event(as: :event4, name: 'Upcoming event', prices: [0])

    xhr_get "/o/#{@organisation.slug}/events", minimal: 1, recordings: 1
    body = last_response.body
    assert_includes body, 'Newer recorded event'
    assert_includes body, 'Older recorded event'
    assert_operator body.index('Newer recorded event'), :<, body.index('Older recorded event')
    refute_includes body, 'Unrecorded past event'
    refute_includes body, 'Upcoming event'

    carousel = @organisation.carousels.create!(name: 'A carousel')
    get "/o/#{@organisation.slug}/events", minimal: 1, recordings: 1
    assert_includes last_response.body, "id=\"carousel-#{carousel.id}\""
    # With the referer the embedding page sends: Rack::Attack challenges a search without one
    get "/o/#{@organisation.slug}/events", { minimal: 1, recordings: 1, search: 1, display: 'grid' }, { 'HTTP_REFERER' => 'https://example.com/' }
    refute_includes last_response.body, "id=\"carousel-#{carousel.id}\""
    assert_includes last_response.body, 'id="events-grid"'

    xhr_get "/o/#{@organisation.slug}/events", minimal: 1, past: 1
    body = last_response.body
    ['Newer recorded event', 'Unrecorded past event', 'Older recorded event'].each { |name| assert_includes body, name }
    refute_includes body, 'Upcoming event'
  end

  test 'a search near a place ticks In person and unticks Online, and ticking Online empties near, as an event is near one only in person' do
    create_event(as: :in_person_event, name: 'Breathwork in Gamla Stan')
    create_event(as: :online_event, name: 'Breathwork online', location: 'Online')
    [@in_person_event, @online_event].each { |event| event.set(browsable: true) }
    # Geocoding in tests puts everywhere at Gamla Stan
    Location.stub(:bounds_for, [[18.0, 59.3], [18.1, 59.4]]) do
      visit '/events?near=Stockholm&online=1'
      assert page.has_checked_field?('In person')
      assert page.has_unchecked_field?('Online')
      assert page.has_content?('Breathwork in Gamla Stan')
      assert page.has_no_content?('Breathwork online')
      # And Online isn't near anywhere, so ticking it empties Near
      check 'Online'
      assert page.has_current_path?(/online=1/)
      assert page.has_field?('near', with: '')
      assert page.has_content?('Breathwork online')
    end
    # near=online is the online events, as before
    visit '/events?near=online'
    assert page.has_unchecked_field?('In person')
  end

  test "an organisation's Location select adds its suffix to local groups, but not to one named after a country" do
    create_organisation(near_select_suffix: ', UK')
    # The select is shown with the carousel buttons
    @organisation.carousels.create!(name: 'Retreats', button: true)
    %w[Bristol Portugal].each do |name|
      local_group = FactoryBot.create(:local_group, organisation: @organisation, account: @account, name: name)
      create_event(as: :"#{name.downcase}_event", local_group: local_group)
    end
    visit "/o/#{@organisation.slug}/events"
    assert page.has_select?('near', with_options: ['Bristol, UK', 'Portugal'])
    assert page.has_no_select?('near', with_options: ['Portugal, UK'])
  end

  # Six carousel buttons, Carousel 0 to Carousel 5, each with an event of its own (@carousel_event0 to @carousel_event5),
  # in @carousels
  def create_carousel_button_events
    create_organisation
    @carousels = (0..5).map do |i|
      tag = FactoryBot.create(:event_tag, name: "carouseltag#{i}")
      carousel = @organisation.carousels.create!(name: "Carousel #{i}", button: true, o: i)
      carousel.carouselships.create!(event_tag: tag)
      event = create_event(as: :"carousel_event#{i}", name: "Carousel event #{i}")
      event.event_tagships.create!(event_tag: tag)
      assert_equal [carousel.id], event.reload.carousel_ids
      carousel
    end
  end

  test 'a listing filtered by more than five carousels uses the last five' do
    covers 'events/carousel-buttons-select-five@83a2a4'
    covers_route 'GET /o/:slug/events'
    create_carousel_button_events
    # Rack::Attack challenges a filtered listing without a referer
    listing = lambda do |ids|
      xhr_get "/o/#{@organisation.slug}/events", { carousel_ids: ids.map { |i| @carousels[i].id.to_s } }, 'HTTP_REFERER' => 'https://example.com/'
      assert_equal 200, last_response.status
      (0..5).select { |i| last_response.body.include?("Carousel event #{i}") }
    end
    assert_equal [0], listing.call([0])
    assert_equal [0, 1, 2, 3, 4], listing.call([0, 1, 2, 3, 4])
    assert_equal [1, 2, 3, 4, 5], listing.call([0, 1, 2, 3, 4, 5])
    # Repeats count once, so they don't push others out
    assert_equal [0, 1], listing.call([0, 1, 1, 1, 1, 1, 1])
  end

  test 'selecting a sixth carousel button drops the first one selected' do
    covers 'events/carousel-buttons-select-five@83a2a4'
    create_carousel_button_events
    visit "/o/#{@organisation.slug}/events?#{(0..4).map { |i| "carousel_ids[]=#{@carousels[i].id}" }.join('&')}"
    assert page.has_content?('Carousel event 0')
    assert page.has_content?('Carousel event 4')
    assert page.has_no_content?('Carousel event 5')
    click_on 'Carousel 5'
    assert page.has_content?('Carousel event 5')
    assert page.has_content?('Carousel event 1')
    assert page.has_no_content?('Carousel event 0')
    assert page.has_css?('button.btn-outline-primary', text: 'Carousel 0')
    assert page.has_css?('button.btn-primary', text: 'Carousel 5')
  end

  # Five events of one organisation near Gamla Stan: one that's listed, and one each locked, past, not browsable and secret
  def create_public_feed_events
    create_event(as: :listed_event, name: 'Listed meditation', start_time: 10.days.from_now, end_time: 10.days.from_now + 2.hours)
    create_event(as: :later_event, name: 'Later meditation', start_time: 40.days.from_now, end_time: 40.days.from_now + 2.hours)
    create_event(as: :other_event, name: 'Listed dance', start_time: 12.days.from_now, end_time: 12.days.from_now + 2.hours)
    create_event(as: :locked_event, name: 'Locked meditation', start_time: 10.days.from_now, end_time: 10.days.from_now + 2.hours)
    create_event(as: :past_event, name: 'Past meditation', start_time: 3.days.ago, end_time: 3.days.ago + 2.hours)
    create_event(as: :unbrowsable_event, name: 'Unbrowsable meditation', start_time: 10.days.from_now, end_time: 10.days.from_now + 2.hours)
    create_event(as: :secret_event, name: 'Secret meditation', start_time: 10.days.from_now, end_time: 10.days.from_now + 2.hours)
    [@listed_event, @later_event, @other_event, @locked_event, @past_event, @secret_event].each { |event| event.set(browsable: true) }
    @unbrowsable_event.set(browsable: false)
    @locked_event.set(locked: true)
    @secret_event.set(secret: true)
  end

  SYDNEY = 'Australia/Sydney'.freeze

  # At 7 a.m. on 7 December in Sydney, still 6 December in UTC: an event that ended yesterday afternoon in Sydney, and
  # one this morning
  def travel_to_sydney_morning(&)
    sydney = Time.find_zone!(SYDNEY)
    travel_to(sydney.local(2026, 12, 7, 7)) do
      assert_equal Date.new(2026, 12, 6), Time.now.utc.to_date
      create_event(as: :yesterday_event, start_time: sydney.local(2026, 12, 6, 13), end_time: sydney.local(2026, 12, 6, 15))
      create_event(as: :today_event, start_time: sydney.local(2026, 12, 7, 9), end_time: sydney.local(2026, 12, 7, 11))
      [@yesterday_event, @today_event].each { |event| event.set(browsable: true) }
      yield
    end
  end

  test "upcoming events start from the viewer's today, at midnight where they are, not the server's" do
    covers_route 'GET /events'
    travel_to_sydney_morning do
      @account.set(time_zone: SYDNEY)
      sign_in_with_rack(@account)
      assert_equal [@today_event.id.to_s], map_event_ids
    end
  end

  test "an event is future, past, started and finished by midnight where the viewer is, as the listing's query counts it" do
    travel_to_sydney_morning do
      Time.use_zone(SYDNEY) do
        today = Time.zone.today
        assert_equal Date.new(2026, 12, 7), today
        assert_equal [@today_event.id], Event.and(:id.in => [@yesterday_event.id, @today_event.id]).future.pluck(:id)
        assert_equal [@today_event.id], Event.and(:id.in => [@yesterday_event.id, @today_event.id]).future(today).pluck(:id)

        assert_equal true, @today_event.reload.future?
        assert_equal true, @today_event.future?(today)
        assert_equal false, @today_event.past?(today)
        assert_equal false, @yesterday_event.reload.future?
        assert_equal true, @yesterday_event.past?
        assert_equal true, @yesterday_event.started?
        assert_equal true, @yesterday_event.finished?
        assert_equal false, @today_event.started?
        assert_equal false, @today_event.finished?
      end
    end
  end

  test "trending counts a week's orders back from midnight where the viewer is" do
    Time.use_zone(SYDNEY) do
      day = Time.zone.today + 10
      create_event(as: :ordered, start_time: day.in_time_zone + 1.week, end_time: day.in_time_zone + 1.week + 2.hours)
      create_event(as: :sooner, start_time: day.in_time_zone + 1.day, end_time: day.in_time_zone + 1.day + 2.hours)
      [@ordered, @sooner].each { |event| event.set(browsable: true, has_image: true, hidden_from_homepage: false) }
      # Early on the morning a week before, in Sydney: still the day before in UTC
      created_at = (day - 7).in_time_zone + 5.hours
      assert_operator created_at.utc.to_date, :<, day - 7
      Order.create!(event: @ordered, account: FactoryBot.create(:account), value: 10, payment_completed: true, currency: 'GBP').set(created_at: created_at)

      assert_equal [@ordered.id, @sooner.id], Event.and(:id.in => [@ordered.id, @sooner.id]).trending_ids(day)
    end
  end

  def map_event_ids(params = {})
    get '/events.json', { west: 17, south: 59, east: 19, north: 60 }.merge(params)
    assert_equal 200, last_response.status
    app = Dandelion::App.new!
    JSON.parse(last_response.body)['points'].map { |point| app.decrypt_map_id(point['id'])[:id] }.sort
  end

  test "the events map lists only browsable, future, unlocked public events, by search and date" do
    covers_route 'GET /events'
    create_public_feed_events
    assert [@listed_event, @locked_event, @past_event, @unbrowsable_event, @secret_event].all?(&:coordinates)

    assert_equal [@listed_event, @later_event, @other_event].map { |event| event.id.to_s }.sort, map_event_ids
    assert_equal [@listed_event, @later_event].map { |event| event.id.to_s }.sort, map_event_ids(q: 'meditation')
    assert_equal [@listed_event, @other_event].map { |event| event.id.to_s }.sort, map_event_ids(to: 20.days.from_now.to_date.to_s)
    assert_equal [@listed_event.id.to_s], map_event_ids(q: 'meditation', to: 20.days.from_now.to_date.to_s)
    # Outside the map's box, nothing
    assert_equal [], map_event_ids(west: 0, south: 0, east: 1, north: 1)
  end

  test 'the events ICS feed parses and lists only browsable, future, unlocked public events, by search' do
    create_public_feed_events

    get '/events.ics'
    assert_equal 200, last_response.status
    calendar = Icalendar::Calendar.parse(last_response.body).sole
    assert_equal ['Dandelion'], calendar.custom_property('x_wr_calname').map(&:to_s)
    assert_equal [@listed_event, @later_event, @other_event].map { |event| event.id.to_s }.sort, calendar.events.map { |event| event.uid.to_s }.sort
    assert_equal "#{ENV['BASE_URI']}/e/#{@listed_event.slug}", calendar.events.detect { |event| event.uid.to_s == @listed_event.id.to_s }.description.to_s

    get '/events.ics', q: 'meditation'
    calendar = Icalendar::Calendar.parse(last_response.body).sole
    assert_equal [@listed_event, @later_event].map { |event| event.id.to_s }.sort, calendar.events.map { |event| event.uid.to_s }.sort
  end
end
