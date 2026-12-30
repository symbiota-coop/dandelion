Rack::Attack.cache.store = RedisCache.store

BOT_USER_AGENT_PATTERNS = %w[bot crawler indexer spider scraper].map { |pattern| ["/#{pattern}", "#{pattern}/", "-#{pattern}", "#{pattern}-"] }.flatten.freeze
LISTING_PATH_PATTERNS = [%r{^/events$}, %r{^/o/[a-z0-9-]+/events$}].freeze
BLOCKED_PATH_PATTERNS = [%r{^/search$}, *LISTING_PATH_PATTERNS].freeze
THROTTLED_PATH_PATTERNS = BLOCKED_PATH_PATTERNS + [%r{^/events\.ics$}, %r{^/o/[a-z0-9-]+/events\.ics$}].freeze
BLOCKED_IP_PREFIXES = ENV['BLOCKED_IP_PREFIXES']&.split(',')&.map(&:strip) || []

# Characters not expected in valid X-Requested-With values (XMLHttpRequest or Android package names)
INVALID_XHR_HEADER_CHARS = %r{[^A-Za-z0-9_./-]}

BLOCK_BOTS_USING_SEARCH = 'block bots using search'.freeze
JS_CHALLENGE = 'js challenge'.freeze
INVALID_XHR_HEADER = 'invalid xhr header'.freeze
BLOCKED_IP_RANGE = 'blocked ip range'.freeze

bot_request = ->(request) { request.user_agent && BOT_USER_AGENT_PATTERNS.any? { |pattern| request.user_agent.downcase.include?(pattern) } }
blocked_path = ->(request) { BLOCKED_PATH_PATTERNS.any? { |pattern| request.path.match?(pattern) } }
throttled_path = ->(request) { THROTTLED_PATH_PATTERNS.any? { |pattern| request.path.match?(pattern) } }
unfiltered_listing = lambda do |request|
  request.query_string.blank? && LISTING_PATH_PATTERNS.any? { |pattern| request.path.match?(pattern) }
end
filtered_listing = lambda do |request|
  request.params['q'] || request.params['search'] || request.params['carousel_ids']
end
invalid_xhr_header = lambda do |request|
  xhr = request.env['HTTP_X_REQUESTED_WITH']
  xhr && xhr != 'XMLHttpRequest' && xhr.match?(INVALID_XHR_HEADER_CHARS)
end
real_ip = ->(request) { request.env['HTTP_CF_CONNECTING_IP'] || request.env['HTTP_X_FORWARDED_FOR'] || request.ip }

Rack::Attack.blocklist(BLOCKED_IP_RANGE) do |request|
  BLOCKED_IP_PREFIXES.any? { |prefix| real_ip.call(request)&.start_with?(prefix) }
end

# Refuses only the request itself, never the IP afterwards: another site's page can make its visitors' browsers send
# this header, so remembering the IP would lock out people who did nothing, and everyone who shares their address
Rack::Attack.blocklist(INVALID_XHR_HEADER) do |request|
  invalid_xhr_header.call(request)
end

Rack::Attack.blocklist(BLOCK_BOTS_USING_SEARCH) do |request|
  blocked_path.call(request) && filtered_listing.call(request) && bot_request.call(request)
end

Rack::Attack.blocklist(JS_CHALLENGE) do |request|
  blocked_path.call(request) && filtered_listing.call(request) && request.referer.nil?
end

Rack::Attack.blocklisted_responder = lambda do |request|
  case request.env['rack.attack.matched']
  when BLOCKED_IP_RANGE
    [403, {}, [I18n.t('lib.rack_attack_throttle.ip_range_blocked', email: ENV['CONTACT_EMAIL'])]]
  when BLOCK_BOTS_USING_SEARCH
    [403, {}, [I18n.t('lib.rack_attack_throttle.bots_search', email: ENV['CONTACT_EMAIL'])]]
  when JS_CHALLENGE
    json_uri = request.env['REQUEST_URI'].to_s.to_json
    escaped_uri = ERB::Util.json_escape(json_uri)
    [403, { 'Content-Type' => 'text/html' }, ["<script>window.location = #{escaped_uri};</script>"]]
  when INVALID_XHR_HEADER
    [403, {}, [I18n.t('lib.rack_attack_throttle.malicious_headers', email: ENV['CONTACT_EMAIL'])]]
  end
end

# Listings with no filters aren't counted: a search engine rendering one asks for it twice, as the page and then its
# results (a pagelet's XHR), so a limit of one left Google indexing /events without its events. It's the endless
# combinations of filters that bots hammer, and ListingConcurrencyLimit caps what listings of any kind can take up
Rack::Attack.throttle('throttle bots', limit: 1, period: 1.hour) do |request|
  "#{request.user_agent}:#{request.path}" if throttled_path.call(request) && !unfiltered_listing.call(request) && bot_request.call(request)
end
