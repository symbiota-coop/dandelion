require_relative 'test_config'

# The requests Rack::Attack refuses for their X-Requested-With header (lib/security/rack_attack_throttle.rb): only the
# request that carries a bad one, as another site's page can make its visitors' browsers send it
class RackAttackTest < ActiveSupport::TestCase
  include Rack::Test::Methods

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
end
