require_relative '../test_config'

# The filtered listing budgets (lib/security/rack_attack_throttle.rb): signed-out filtered requests to an organisation's
# listing are counted per organisation, whatever IP or user agent sends them, and turned away with a 503 over the limit,
# unless they carry the pass (ListingPass) a browser gets with a listing page, which has budgets of its own
class EventListingBudgetTest < ActiveSupport::TestCase
  include Rack::Test::Methods

  LIMIT = FILTERED_LISTING_LIMIT[:limit]
  PASS_LIMIT = LISTING_PASS_LIMIT[:limit]
  PASS_ORGANISATION_LIMIT = LISTING_PASS_ORGANISATION_LIMIT[:limit]
  # Rack::Attack challenges a filtered listing without a referer, and Rack::Protection refuses JSON to another site's
  REFERER = { 'HTTP_REFERER' => 'http://example.org/' }.freeze
  BROWSER = { 'HTTP_ACCEPT' => 'text/html,application/xhtml+xml,*/*;q=0.8' }.freeze
  XHR = { 'HTTP_X_REQUESTED_WITH' => 'XMLHttpRequest' }.freeze

  # The budgets' periods are clock minutes, so a test that crossed into the next would find them spent again
  setup { travel_to Time.zone.now.beginning_of_minute + 1.second }

  # A filtered request to the organisation's listing from its own IP and user agent, as each of the crawler's came
  def filtered_get(organisation, number, path: "/o/#{organisation.slug}/events", params: { search: 1, carousel_ids: [BSON::ObjectId.new.to_s] }, env: {})
    ip = "203.0.#{number / 250}.#{(number % 250) + 1}"
    get path, params, REFERER.merge('REMOTE_ADDR' => ip, 'HTTP_CF_CONNECTING_IP' => ip, 'HTTP_USER_AGENT' => "Browser/#{number}").merge(env)
  end

  # Spends the organisation's budget for this minute from LIMIT different IPs, with each filter and URL that counts
  def spend_budget(organisation)
    filters = [{ search: 1 }, { q: 'breath' }, { carousel_ids: [BSON::ObjectId.new.to_s] }, { event_tag_id: BSON::ObjectId.new.to_s }]
    paths = ["/o/#{organisation.slug}/events", "/o/#{organisation.slug}/events.json", "/o/#{organisation.slug}/events.ics", "/o/#{organisation.slug}/events/"]
    LIMIT.times do |number|
      filtered_get(organisation, number, path: paths[number % paths.length], params: filters[number % filters.length].merge(display: 'grid'))
      assert_equal 200, last_response.status, "request #{number + 1} of #{LIMIT}"
    end
  end

  # The pass the last response gave, or nil
  def pass_given
    Array(last_response.headers['set-cookie']).join("\n")[/#{ListingPass::COOKIE}=([^;]+)/, 1]
  end

  # Opens the organisation's plain listing page in a new browser, which keeps the pass it's given
  def open_listing_page(organisation)
    clear_cookies
    get "/o/#{organisation.slug}/events", {}, REFERER.merge(BROWSER)
    assert_equal 200, last_response.status
    pass_given.tap { |pass| assert pass, 'no pass given' }
  end

  test 'signed-out filtered requests to an organisation are turned away over its budget, whatever their IPs' do
    covers_route 'GET /o/:slug/events'
    create_event
    spend_budget(@organisation)

    filtered_get(@organisation, LIMIT)
    assert_equal 503, last_response.status
    retry_after = Integer(last_response.headers['retry-after'])
    assert_operator retry_after, :>, 0
    assert_operator retry_after, :<=, 60
    assert_equal ListingConcurrencyLimit::BUSY_MESSAGE, last_response.body

    filtered_get(@organisation, LIMIT + 1, path: "/o/#{@organisation.slug}/events.ics", params: { event_tag_id: BSON::ObjectId.new.to_s })
    assert_equal 503, last_response.status
    assert_equal ListingConcurrencyLimit::BUSY_MESSAGE, last_response.body
    assert_nil pass_given

    # A browser's page gets the page that reloads itself when the budget comes round again
    filtered_get(@organisation, LIMIT + 2, env: BROWSER)
    assert_equal 503, last_response.status
    assert_includes last_response.content_type, 'text/html'
    assert_includes last_response.body, %(<meta http-equiv="refresh" content="#{last_response.headers['retry-after']}">)
  end

  test 'over the budget, signed-in visitors, unfiltered listings and other organisations are still served' do
    create_event
    other_organisation = FactoryBot.create(:organisation)
    spend_budget(@organisation)
    filtered_get(@organisation, LIMIT)
    assert_equal 503, last_response.status

    get "/o/#{@organisation.slug}/events", {}, REFERER.merge('REMOTE_ADDR' => '198.51.100.1')
    assert_equal 200, last_response.status
    get "/o/#{@organisation.slug}/events.ics", {}, REFERER.merge('REMOTE_ADDR' => '198.51.100.1')
    assert_equal 200, last_response.status
    assert_includes last_response.body, @event.name

    filtered_get(other_organisation, LIMIT + 1)
    assert_equal 200, last_response.status

    sign_in_with_rack(@account)
    filtered_get(@organisation, LIMIT + 2, path: "/o/#{@organisation.slug}/events.ics", params: { search: 1 })
    assert_equal 200, last_response.status
    assert_includes last_response.body, @event.name
  end

  test 'the budget comes round again after a minute' do
    create_event
    spend_budget(@organisation)
    filtered_get(@organisation, LIMIT)
    assert_equal 503, last_response.status

    travel 1.minute
    filtered_get(@organisation, LIMIT + 1)
    assert_equal 200, last_response.status
  end

  test 'a request turned away makes no database queries' do
    create_event
    spend_budget(@organisation)

    commands = mongo_commands_during { filtered_get(@organisation, LIMIT) }
    assert_equal 503, last_response.status
    assert_empty commands

    # The same request in budget does query, so the check above could fail
    travel 1.minute
    commands = mongo_commands_during { filtered_get(@organisation, LIMIT + 1) }
    assert_equal 200, last_response.status
    refute_empty commands
  end

  test 'a browser that opened a listing page gets past the budget crawlers used up' do
    create_event
    spend_budget(@organisation)
    filtered_get(@organisation, LIMIT)
    assert_equal 503, last_response.status

    open_listing_page(@organisation)
    cookie = Array(last_response.headers['set-cookie']).join("\n")
    assert_match(/#{ListingPass::COOKIE}=[^;]+; path=\/; max-age=86400; httponly; samesite=lax/i, cookie)
    # The page's results, by XHR from a new IP, as on a phone that changes network
    filtered_get(@organisation, LIMIT + 1, params: { search: 1 }, env: XHR)
    assert_equal 200, last_response.status
    assert_includes last_response.body, @event.name
    assert_nil pass_given

    clear_cookies
    filtered_get(@organisation, LIMIT + 2, params: { search: 1 }, env: XHR)
    assert_equal 503, last_response.status
  end

  test 'a page turned away gives a pass, so its reload gets through' do
    create_event
    spend_budget(@organisation)

    params = { search: 1, carousel_ids: [BSON::ObjectId.new.to_s], minimal: 1 }
    filtered_get(@organisation, LIMIT, params:, env: BROWSER)
    assert_equal 503, last_response.status
    assert pass_given
    filtered_get(@organisation, LIMIT, params:, env: BROWSER)
    assert_equal 200, last_response.status
  end

  test 'each pass has a budget of its own, and pass holders one per organisation' do
    create_event
    other_organisation = FactoryBot.create(:organisation)

    (PASS_ORGANISATION_LIMIT / PASS_LIMIT).times do |browser|
      open_listing_page(@organisation)
      PASS_LIMIT.times do |number|
        filtered_get(@organisation, number, env: XHR)
        assert_equal 200, last_response.status, "browser #{browser + 1}, request #{number + 1} of #{PASS_LIMIT}"
      end
      filtered_get(@organisation, PASS_LIMIT, env: XHR)
      assert_equal 503, last_response.status, "browser #{browser + 1} over its own budget"
      assert_equal ListingConcurrencyLimit::BUSY_MESSAGE, last_response.body
    end

    # Pass holders have spent the organisation's budget for them, but not the one for requests without a pass
    open_listing_page(@organisation)
    filtered_get(@organisation, 0, env: XHR)
    assert_equal 503, last_response.status
    filtered_get(other_organisation, 1, env: XHR)
    assert_equal 200, last_response.status
    clear_cookies
    filtered_get(@organisation, 2, env: XHR)
    assert_equal 200, last_response.status
  end

  test 'a forged or expired pass counts as none' do
    create_event
    pass = open_listing_page(@organisation)
    clear_cookies
    spend_budget(@organisation)

    set_cookie "#{ListingPass::COOKIE}=forged"
    filtered_get(@organisation, LIMIT)
    assert_equal 503, last_response.status
    set_cookie "#{ListingPass::COOKIE}=#{pass}"
    filtered_get(@organisation, LIMIT + 1)
    assert_equal 200, last_response.status

    travel ListingPass::LIFETIME + 1.minute
    clear_cookies
    spend_budget(@organisation)
    set_cookie "#{ListingPass::COOKIE}=#{pass}"
    filtered_get(@organisation, LIMIT + 2)
    assert_equal 503, last_response.status
  end

  test 'in production the pass is one browsers send inside an embedding site\'s iframe' do
    headers = {}
    Padrino.stub(:env, :production) { ListingPass.give({}, headers) }
    cookie = headers['set-cookie']
    assert_match(/\A#{ListingPass::COOKIE}=[^;]+; path=\/; max-age=86400; secure; httponly; samesite=none; partitioned\z/i, cookie)

    # And the pass it gives is one it takes
    token = cookie[/\A#{ListingPass::COOKIE}=([^;]+)/, 1]
    assert ListingPass.id('HTTP_COOKIE' => "#{ListingPass::COOKIE}=#{token}")
    assert_nil ListingPass.id('HTTP_COOKIE' => "#{ListingPass::COOKIE}=#{token.reverse}")
  end
end
