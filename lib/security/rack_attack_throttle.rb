Rack::Attack.cache.store = ActiveSupport::Cache::RedisCacheStore.new(url: ENV['REDIS_URL'])

BOT_USER_AGENT_PATTERNS = %w[bot crawler indexer spider scraper].map { |pattern| ["/#{pattern}", "#{pattern}/", "-#{pattern}", "#{pattern}-"] }.flatten.freeze
BLOCKED_PATH_PATTERNS = [%r{^/search$}, %r{^/events$}, %r{^/o/[a-z0-9-]+/events$}].freeze
THROTTLED_PATH_PATTERNS = BLOCKED_PATH_PATTERNS + [%r{^/events\.ics$}, %r{^/o/[a-z0-9-]+/events\.ics$}].freeze
BLOCKED_IP_PREFIXES = ENV['BLOCKED_IP_PREFIXES']&.split(',')&.map(&:strip) || []

# Characters not expected in valid X-Requested-With values (XMLHttpRequest or Android package names)
INVALID_XHR_HEADER_CHARS = %r{[^A-Za-z0-9_./-]}

BLOCK_BOTS_USING_SEARCH = 'block bots using search'.freeze
JS_CHALLENGE = 'js challenge'.freeze
INVALID_XHR_HEADER = 'invalid xhr header'.freeze
BLOCKED_IP_RANGE = 'blocked ip range'.freeze
FILTERED_LISTING_BUDGET = 'filtered listing budget'.freeze
LISTING_PASS_BUDGET = 'listing pass budget'.freeze
LISTING_PASS_ORGANISATION_BUDGET = 'listing pass organisation budget'.freeze
LISTING_BUDGETS = [FILTERED_LISTING_BUDGET, LISTING_PASS_BUDGET, LISTING_PASS_ORGANISATION_BUDGET].freeze

bot_request = ->(request) { request.user_agent && BOT_USER_AGENT_PATTERNS.any? { |pattern| request.user_agent.downcase.include?(pattern) } }
blocked_path = ->(request) { BLOCKED_PATH_PATTERNS.any? { |pattern| request.path.match?(pattern) } }
throttled_path = ->(request) { THROTTLED_PATH_PATTERNS.any? { |pattern| request.path.match?(pattern) } }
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

Rack::Attack.blocklist(INVALID_XHR_HEADER) do |request|
  key = "invalid-xhr:#{real_ip.call(request)}"

  if invalid_xhr_header.call(request)
    Rack::Attack.cache.store.write(key, true, expires_in: 6.hours)
    true
  else
    Rack::Attack.cache.store.read(key)
  end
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
    [403, {}, ["Forbidden: Your IP range has been blocked due to suspicious activity. Please email #{ENV['CONTACT_EMAIL']} if you believe you have received this message in error."]]
  when BLOCK_BOTS_USING_SEARCH
    [403, {}, ["Forbidden: Bots are not permitted to use search features. Please email #{ENV['CONTACT_EMAIL']} if you believe you have received this message in error."]]
  when JS_CHALLENGE
    json_uri = request.env['REQUEST_URI'].to_s.to_json
    escaped_uri = ERB::Util.json_escape(json_uri)
    [403, { 'Content-Type' => 'text/html' }, ["<script>window.location = #{escaped_uri};</script>"]]
  when INVALID_XHR_HEADER
    [403, {}, ["Forbidden: Malicious request headers detected. Your IP has been temporarily blocked. Please email #{ENV['CONTACT_EMAIL']} if you believe you have received this message in error."]]
  end
end

# Crawlers on residential proxies request an organisation's listing with a different combination of filters each time,
# from a different IP and user agent each time, so no throttle by IP or user agent sees them: on 5 Dec 2026 one sent
# /o/the-psychedelic-society/events ~8,700 times in half an hour (~290 a minute, at 0.6-1.5s each), and Atlas raised a
# CPU alert. So signed-out filtered listings get a budget per organisation, whoever sends them, and are turned away at
# once over it, before any database work. Signed-in visitors are never counted, and unfiltered listings never turned
# away, so a visitor arriving on the plain page always gets it.
#
# The limit, from the traces of 4-5 Dec 2026 (all that was kept), with the scraper hours and any user agent making over
# 20 a minute to one organisation left out: the busiest minute for any organisation was 25 (The Psychedelic Society,
# from 7 user agents), and most never reach 10. One limit for all: the busiest organisations are the biggest, and a
# crawler's per-organisation bursts (~90 a minute on each in turn) are well over it. /events isn't budgeted: under one
# key, a crawler would turn away every signed-out search on the site, and its traces were nearly all crawlers too, so
# give no real peak to set a limit from; ListingConcurrencyLimit still caps it
FILTERED_LISTING_LIMIT = { limit: 60, period: 1.minute }.freeze
# Browsers that opened a listing page carry a pass (ListingPass) and skip that budget, which crawlers without cookies
# use up, so a visitor's own requests still get through. A pass costs a page request, so a crawler that kept them could
# get through too: each pass gets 30 a minute, more than one visitor clicking through filters makes (no user agent made
# over 20 a minute to one organisation but crawlers), and pass holders together get 120 a minute per organisation,
# nearly five times the busiest real minute, which caps the listings even then
LISTING_PASS_LIMIT = { limit: 30, period: 1.minute }.freeze
LISTING_PASS_ORGANISATION_LIMIT = { limit: 120, period: 1.minute }.freeze

# The organisation slug of a signed-out filtered listing request, or nil
budgeted_listing_slug = lambda do |request|
  next unless request.get? || request.head?
  next unless (match = request.path.match(ListingConcurrencyLimit::ORGANISATION_PATH))
  next unless filtered_listing.call(request) || request.params['event_tag_id']
  next if ListingConcurrencyLimit.signed_in?(request.env)

  match[:slug].downcase
end

Rack::Attack.throttle(FILTERED_LISTING_BUDGET, **FILTERED_LISTING_LIMIT) do |request|
  slug = budgeted_listing_slug.call(request)
  "filtered-listing:#{slug}" if slug && !ListingPass.id(request.env)
end

Rack::Attack.throttle(LISTING_PASS_BUDGET, **LISTING_PASS_LIMIT) do |request|
  pass = ListingPass.id(request.env)
  "listing-pass:#{pass}" if pass && budgeted_listing_slug.call(request)
end

Rack::Attack.throttle(LISTING_PASS_ORGANISATION_BUDGET, **LISTING_PASS_ORGANISATION_LIMIT) do |request|
  slug = budgeted_listing_slug.call(request)
  "listing-pass-organisation:#{slug}" if slug && ListingPass.id(request.env)
end

Rack::Attack.throttled_responder = lambda do |request|
  match_data = request.env['rack.attack.match_data']
  retry_after = match_data[:period] - (match_data[:epoch_time] % match_data[:period])
  case request.env['rack.attack.matched']
  when *LISTING_BUDGETS
    ListingConcurrencyLimit.busy(request.env, retry_after)
  else
    [429, { 'content-type' => 'text/plain', 'retry-after' => retry_after.to_s }, ["Retry later\n"]]
  end
end

Rack::Attack.throttle('throttle bots', limit: 1, period: 1.hour) do |request|
  "#{request.user_agent}:#{request.path}" if throttled_path.call(request) && bot_request.call(request)
end

# Splitting a Stripe CSV can take seconds of a web process, so each IP gets a few at a time
STRIPE_ROW_SPLITTER_LIMIT = { limit: 10, period: 10.minutes }.freeze
Rack::Attack.throttle('stripe row splitter', **STRIPE_ROW_SPLITTER_LIMIT) do |request|
  real_ip.call(request) if request.post? && request.path == '/stripe_row_splitter'
end
