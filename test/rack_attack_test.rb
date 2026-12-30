require_relative 'test_config'

# What Rack::Attack refuses (lib/security/rack_attack_throttle.rb): requests with a bad X-Requested-With header, only the
# request that carries it, as another site's page can make its visitors' browsers send it; and bots' repeated requests
# for filtered listings, but not for the plain ones, which search engines need to index
class RackAttackTest < ActiveSupport::TestCase
  include Rack::Test::Methods

  GOOGLEBOT = { 'HTTP_USER_AGENT' => 'Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)' }.freeze
  XHR = { 'HTTP_X_REQUESTED_WITH' => 'XMLHttpRequest' }.freeze
  VISITOR = { 'HTTP_CF_CONNECTING_IP' => '203.0.113.77' }.freeze

  test 'a request with a malformed X-Requested-With is refused, and says nothing of blocking the IP' do
    get '/health', {}, VISITOR
    assert_equal 200, last_response.status

    ['a b', '<script>', "XMLHttpRequest' OR 1=1"].each do |value|
      get '/health', {}, VISITOR.merge('HTTP_X_REQUESTED_WITH' => value)
      assert_equal 403, last_response.status, value
      assert_includes last_response.body, 'Malicious request headers detected.'
      refute_match(/\bIP\b/, last_response.body)
    end
  end

  test "a refused header doesn't lock out later requests from the same IP" do
    get '/', {}, VISITOR.merge('HTTP_ORIGIN' => 'https://other-site.example', 'HTTP_X_REQUESTED_WITH' => 'a b')
    assert_equal 403, last_response.status

    get '/health', {}, VISITOR
    assert_equal 200, last_response.status
    get '/health', {}, VISITOR.merge('HTTP_X_REQUESTED_WITH' => 'XMLHttpRequest')
    assert_equal 200, last_response.status
  end

  test "scripts' and Android apps' X-Requested-With values pass" do
    ['XMLHttpRequest', 'com.android.browser', 'org.telegram.messenger', 'com.example.my_app'].each do |value|
      get '/health', {}, VISITOR.merge('HTTP_X_REQUESTED_WITH' => value)
      assert_equal 200, last_response.status, value
    end
  end

  test 'a search engine can load a listing and then its events, after crawling a filtered one' do
    covers_route 'GET /events'
    covers_route 'GET /o/:slug/events'
    create_event(name: 'Listed for Google')
    @event.set(browsable: true)

    ['/events', "/o/#{@organisation.slug}/events"].each do |path|
      get path, { online: 1 }, GOOGLEBOT
      assert_equal 200, last_response.status, path

      get path, {}, GOOGLEBOT
      assert_equal 200, last_response.status, path
      # As the page's pagelet asks for its results, with an empty query string
      get "#{path}?", {}, GOOGLEBOT.merge(XHR)
      assert_equal 200, last_response.status, path
      assert_includes last_response.body, 'Listed for Google'
    end
  end

  test 'a bot gets one filtered listing an hour, whatever the filter, and a browser as many as it likes' do
    covers_route 'GET /events'
    get '/events', { online: 1 }, GOOGLEBOT
    assert_equal 200, last_response.status
    get '/events', { in_person: 1 }, GOOGLEBOT
    assert_equal 429, last_response.status

    2.times do
      get '/events', { online: 1 }, { 'HTTP_USER_AGENT' => 'Mozilla/5.0 (Macintosh) Safari/605.1.15' }
      assert_equal 200, last_response.status
    end
  end
end
