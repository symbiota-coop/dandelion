require_relative '../test_config'

# ListingConcurrencyLimit: each process runs at most LIMIT signed-out listing requests at once and turns the rest away
# with a 503, so a crawl of the listings leaves threads for the rest of the site. Requests are held inside the route by
# making Event.live wait, as a slow listing query would, from separate Rack sessions on their own threads.
#
# A signed-out visitor whose listing results are turned away (a 503 to the page's results request, when another request
# for the organisation's listings holds its slots) gets them once the listings are free: the pagelet asks again after
# Retry-After, and after a few refusals says they're busy, with a button to try again
class EventListingConcurrencyTest < ActiveSupport::TestCase
  include Rack::Test::Methods
  include Capybara::DSL

  # Runs the block while count signed-out requests for path (LIMIT of /events by default) are held inside the route,
  # then lets them finish, returning their responses
  def while_listings_are_full(path: '/events', count: ListingConcurrencyLimit::LIMIT)
    gate = Queue.new
    arrived = Queue.new
    held = 0
    held_mutex = Mutex.new
    live = Event.method(:live)
    hold = lambda do |*args|
      first = held_mutex.synchronize { (held += 1) <= count }
      if first
        arrived << true
        gate.pop
      end
      live.call(*args)
    end

    responses = []
    Event.stub(:live, hold) do
      threads = Array.new(count) do
        Thread.new { Rack::Test::Session.new(app).get(path).tap { |response| responses << response } }
      end
      count.times { Timeout.timeout(10) { arrived.pop } }
      begin
        yield
      ensure
        count.times { gate << true }
        threads.each { |thread| thread.join(10) }
      end
    end
    responses
  end

  test 'listings beyond the limit are turned away at once while the rest of the site is served' do
    create_event
    held_responses = while_listings_are_full do
      get '/events'
      assert_equal 503, last_response.status
      assert_equal ListingConcurrencyLimit::RETRY_AFTER_SECONDS.to_s, last_response.headers['retry-after']
      assert_equal ListingConcurrencyLimit::BUSY_MESSAGE, last_response.body

      get "/o/#{@organisation.slug}/events", event_tag_id: BSON::ObjectId.new.to_s
      assert_equal 503, last_response.status
      get "/o/#{@organisation.slug}/events.ics"
      assert_equal 503, last_response.status
      # The other URLs Padrino serves the listings at
      ['/events/', '/events.html', '/events.json/', "/o/#{@organisation.slug}/events/", "/o/#{@organisation.slug}/events.html"].each do |path|
        get path
        assert_equal 503, last_response.status, path
      end

      get "/e/#{@event.slug}"
      assert_equal 200, last_response.status
      assert_includes last_response.body, @event.name
    end

    assert_equal [200] * ListingConcurrencyLimit::LIMIT, held_responses.map(&:status)
    get '/events'
    assert_equal 200, last_response.status
  end

  test 'a page a browser opens is turned away with a page that reloads itself, and scripts and feeds with text' do
    create_event
    browser = { 'HTTP_ACCEPT' => 'text/html,application/xhtml+xml,*/*;q=0.8' }
    while_listings_are_full do
      ['/events', "/o/#{@organisation.slug}/events", "/o/#{@organisation.slug}/events.html", '/events/'].each do |path|
        get path, {}, browser
        assert_equal 503, last_response.status, path
        assert_equal ListingConcurrencyLimit::RETRY_AFTER_SECONDS.to_s, last_response.headers['retry-after'], path
        assert_includes last_response.content_type, 'text/html', path
        assert_includes last_response.body, %(<meta http-equiv="refresh" content="#{ListingConcurrencyLimit::RETRY_AFTER_SECONDS}">), path
        assert_includes last_response.body, ListingConcurrencyLimit::BUSY_MESSAGE, path
      end

      # A pagelet's XHR asks for HTML too, but isn't a page to reload
      get "/o/#{@organisation.slug}/events", {}, browser.merge('HTTP_X_REQUESTED_WITH' => 'XMLHttpRequest')
      assert_equal 503, last_response.status
      assert_equal ListingConcurrencyLimit::BUSY_MESSAGE, last_response.body
      ["/o/#{@organisation.slug}/events.ics", '/events.json'].each do |path|
        get path, {}, browser
        assert_equal 503, last_response.status, path
        assert_equal ListingConcurrencyLimit::BUSY_MESSAGE, last_response.body, path
      end
    end
  end

  test "one organisation's listings take at most its share, leaving the rest for other organisations and /events" do
    create_event
    other_organisation = FactoryBot.create(:organisation)
    path = "/o/#{@organisation.slug}/events"
    assert_operator ListingConcurrencyLimit::ORGANISATION_LIMIT, :<, ListingConcurrencyLimit::LIMIT
    from_the_page = { 'HTTP_REFERER' => 'http://example.org/' }

    held_responses = while_listings_are_full(path:, count: ListingConcurrencyLimit::ORGANISATION_LIMIT) do
      get path, { carousel_ids: [BSON::ObjectId.new.to_s] }, from_the_page
      assert_equal 503, last_response.status
      get "#{path}.ics"
      assert_equal 503, last_response.status

      get "/o/#{other_organisation.slug}/events", event_tag_id: BSON::ObjectId.new.to_s
      assert_equal 200, last_response.status
      get '/events'
      assert_equal 200, last_response.status
    end

    assert_equal [200] * ListingConcurrencyLimit::ORGANISATION_LIMIT, held_responses.map(&:status)
    get path, { carousel_ids: [BSON::ObjectId.new.to_s] }, from_the_page
    assert_equal 200, last_response.status
  end

  test 'signed-in sessions are not turned away when listings are full' do
    create_event
    sign_in_with_rack(@account)
    while_listings_are_full do
      get "/o/#{@organisation.slug}/events.ics"
      assert_equal 200, last_response.status
      assert_includes last_response.body, @event.name
    end
  end

  # Turns away the next `refusals` listing requests the page's scripts make with ListingConcurrencyLimit's own busy
  # response, as when the listings are full, but with a Retry-After of a second, so the retries don't take 10s each
  module RefuseListingXhrs
    @mutex = Mutex.new
    @refusals = 0

    class << self
      def refuse(count)
        @mutex.synchronize { @refusals = count }
      end

      def refusals
        @mutex.synchronize { @refusals }
      end

      def take
        @mutex.synchronize do
          next false unless @refusals.positive?

          @refusals -= 1
          true
        end
      end
    end

    def call(env)
      if env['HTTP_X_REQUESTED_WITH'] == 'XMLHttpRequest' && limited?(env) && RefuseListingXhrs.take
        status, headers, body = busy(env)
        return [status, headers.merge('retry-after' => '1'), body]
      end
      super
    end
  end
  ListingConcurrencyLimit.prepend(RefuseListingXhrs)

  # Runs the block with the next count listing XHRs turned away, and none after it, so other files' tests are served
  def refusing_listing_xhrs(count)
    RefuseListingXhrs.refuse(count)
    yield
  ensure
    RefuseListingXhrs.refuse(0)
  end

  test "an organisation's listing results turned away once load when asked again after Retry-After" do
    create_event
    refusing_listing_xhrs(1) do
      visit "/o/#{@organisation.slug}/events"
      assert page.has_content?(@event.name)
      assert_equal 0, RefuseListingXhrs.refusals
      assert page.has_no_content?(ListingConcurrencyLimit::BUSY_MESSAGE)
    end
  end

  test "an organisation's listing results turned away on every retry say they're busy, and load when tried again" do
    create_event
    # The first request and its three retries
    refusing_listing_xhrs(4) do
      visit "/o/#{@organisation.slug}/events"
      assert page.has_content?(ListingConcurrencyLimit::BUSY_MESSAGE)
      assert_equal 0, RefuseListingXhrs.refusals
      assert page.has_no_content?(@event.name)

      click_on 'Try again'
      assert page.has_content?(@event.name)
      assert page.has_no_content?(ListingConcurrencyLimit::BUSY_MESSAGE)
    end
  end
end
