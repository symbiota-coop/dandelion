require_relative '../test_config'

# The filtered listing budget (lib/security/rack_attack_throttle.rb): signed-out filtered requests to an organisation's
# listing are counted per organisation, whatever IP or user agent sends them, and turned away with a 503 over the limit
class EventListingBudgetTest < ActiveSupport::TestCase
  include Rack::Test::Methods

  LIMIT = FILTERED_LISTING_LIMIT[:limit]
  # Rack::Attack challenges a filtered listing without a referer, and Rack::Protection refuses JSON to another site's
  REFERER = { 'HTTP_REFERER' => 'http://example.org/' }.freeze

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

    # A browser's page gets the page that reloads itself when the budget comes round again
    filtered_get(@organisation, LIMIT + 1, env: { 'HTTP_ACCEPT' => 'text/html,application/xhtml+xml,*/*;q=0.8' })
    assert_equal 503, last_response.status
    assert_includes last_response.content_type, 'text/html'
    assert_includes last_response.body, %(<meta http-equiv="refresh" content="#{last_response.headers['retry-after']}">)

    filtered_get(@organisation, LIMIT + 2, path: "/o/#{@organisation.slug}/events.ics", params: { event_tag_id: BSON::ObjectId.new.to_s })
    assert_equal 503, last_response.status
    assert_equal ListingConcurrencyLimit::BUSY_MESSAGE, last_response.body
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
end
