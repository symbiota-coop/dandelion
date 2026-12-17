module Asn
  BASELINE_ASN = 2856
  MIN_BASELINE_PER_HOUR = 250
  # An ASN is listed and scored from listed_from × baseline. Its ratio is its count over threshold × baseline, and its bot
  # % has to beat its country's threshold divided by that ratio: so more requests, a lower bar, and fewer, a higher one
  DETECTION_CONFIGS = [
    { window_length: 1, listed_from: 1.5, threshold: 3.0 },
    { window_length: 3, listed_from: 0.75, threshold: 1.5 }
  ].freeze
  MAX_WINDOW_LENGTH = DETECTION_CONFIGS.map { |c| c[:window_length] }.max
  TIMEZONE = 'Europe/Stockholm'.freeze

  # Big residential ISPs run 10-20% bot, so the floor spares most of them, but not all: Paraguay's Tigo (23201) was
  # blocked at 24.5%. That's deliberate, as we block first and ask questions later: unblocking at /stats/asns is quick,
  # and the email for each block says to review it. So don't raise the floor to spare every ISP
  AUTOBLOCK_BOT_PCT_FLOOR = 20
  AUTOBLOCK_BOT_PCT_DEFAULT = 50
  AUTOBLOCK_BOT_PCT_LOW = 25
  AUTOBLOCK_BOT_PCT_LOW_COUNTRIES = %w[CN RU IN ID VN HK SG MX ZA BR IQ].freeze
  AUTOBLOCK_BOT_PCT_HIGH = 75
  AUTOBLOCK_BOT_PCT_HIGH_COUNTRIES = %w[SE GB].freeze

  # The big companies' crawlers (link previews, search, ads) are never autoblocked. They're matched by number, as
  # analytics and Radar each name a network their own way, and names change: Meta's 32934 is Meta Platforms, Inc. in
  # analytics and FACEBOOK in Radar, so it was autoblocked while this list only named Facebook, Inc., and Google
  # Ireland's 43515 is YOUTUBE in Radar, so it was autoblocked while this list had only Google's American networks
  AUTOBLOCK_SKIP_ASNS = {
    'Amazon' => %w[16509 14618],
    'Google' => %w[15169 396982 19527 16550 36040 36384 36492 41264 43515 139070],
    'Meta' => %w[32934 63293 54115],
    'Microsoft' => %w[8075 8068]
  }.values.flatten.freeze

  # And by name, for their other networks
  AUTOBLOCK_SKIP_ASN_DESCRIPTIONS = [
    'Amazon.com, Inc.',
    'Facebook, Inc.',
    'Meta Platforms, Inc.',
    'Microsoft Corporation',
    'Google LLC'
  ].freeze

  def self.skip_autoblock?(asn, description)
    AUTOBLOCK_SKIP_ASNS.include?(asn.to_s) || skip_autoblock_for_description?(description)
  end

  def self.skip_autoblock_for_description?(description)
    return false if description.nil? || description.to_s.strip.empty?

    AUTOBLOCK_SKIP_ASN_DESCRIPTIONS.include?(description.to_s.strip)
  end

  def self.autoblock_bot_threshold(country)
    return AUTOBLOCK_BOT_PCT_HIGH if AUTOBLOCK_BOT_PCT_HIGH_COUNTRIES.include?(country)

    AUTOBLOCK_BOT_PCT_LOW_COUNTRIES.include?(country) ? AUTOBLOCK_BOT_PCT_LOW : AUTOBLOCK_BOT_PCT_DEFAULT
  end

  def self.autoblock_bot_bar(country, ratio)
    [autoblock_bot_threshold(country) / ratio, AUTOBLOCK_BOT_PCT_FLOOR].max.round(1)
  end

  def self.conn
    Faraday.new(url: 'https://api.cloudflare.com', request: { open_timeout: 10, timeout: 30 }) { |f| f.response :json }
  end

  def self.fetch_rule
    detail = conn.get("/client/v4/zones/#{ENV['CLOUDFLARE_ZONE_ID']}/rulesets/#{ENV['CLOUDFLARE_RULESET_ID']}") do |req|
      req.headers['Authorization'] = "Bearer #{ENV['CLOUDFLARE_API_KEY']}"
    end.body
    detail['success'] && detail['result']['rules']&.find { |r| r['id'] == ENV['CLOUDFLARE_ASN_RULE_ID'] }
  end

  # Replaces the ASN rule's expression, keeping its action and description, and returns Cloudflare's response
  def self.update_rule!(rule, expression)
    conn.patch("/client/v4/zones/#{ENV['CLOUDFLARE_ZONE_ID']}/rulesets/#{ENV['CLOUDFLARE_RULESET_ID']}/rules/#{ENV['CLOUDFLARE_ASN_RULE_ID']}") do |req|
      req.headers['Authorization'] = "Bearer #{ENV['CLOUDFLARE_API_KEY']}"
      req.headers['Content-Type'] = 'application/json'
      req.body = { expression: expression, action: rule['action'], description: rule['description'] }.to_json
    end.body
  end

  def self.blocked_asns(rule)
    rule ? rule['expression'].scan(/ip\.src\.asnum eq (\d+)/).flatten : []
  end

  def self.legit_asns
    Stash.find_by(key: 'legit_asns')&.value&.split(',')&.map(&:strip) || []
  end

  def self.fetch_analytics(hours:)
    since = (Time.now.utc - (hours * 3600)).strftime('%Y-%m-%dT%H:%M:%SZ')
    query = <<~GRAPHQL
      {
        viewer {
          zones(filter: {zoneTag: "#{ENV['CLOUDFLARE_ZONE_ID']}"}) {
            httpRequestsAdaptiveGroups(
              filter: {datetime_geq: "#{since}", cacheStatus: "dynamic", edgeResponseStatus: 200}
              limit: 10000
              orderBy: [count_DESC]
            ) {
              count
              dimensions {
                datetimeHour
                clientAsn
                clientASNDescription
              }
            }
          }
        }
      }
    GRAPHQL
    resp = conn.post('/client/v4/graphql') do |req|
      req.headers['Authorization'] = "Bearer #{ENV['CLOUDFLARE_API_KEY']}"
      req.headers['Content-Type'] = 'application/json'
      req.body = { query: query }.to_json
    end.body
    resp.dig('data', 'viewer', 'zones', 0, 'httpRequestsAdaptiveGroups') || []
  end

  def self.fetch_country_data(hours:)
    since = (Time.now.utc - (hours * 3600)).strftime('%Y-%m-%dT%H:%M:%SZ')
    query = <<~GRAPHQL
      {
        viewer {
          zones(filter: {zoneTag: "#{ENV['CLOUDFLARE_ZONE_ID']}"}) {
            httpRequestsAdaptiveGroups(
              filter: {datetime_geq: "#{since}", cacheStatus: "dynamic", edgeResponseStatus: 200}
              limit: 500
              orderBy: [count_DESC]
            ) {
              count
              dimensions {
                clientAsn
                clientCountryName
              }
            }
          }
        }
      }
    GRAPHQL
    resp = conn.post('/client/v4/graphql') do |req|
      req.headers['Authorization'] = "Bearer #{ENV['CLOUDFLARE_API_KEY']}"
      req.headers['Content-Type'] = 'application/json'
      req.body = { query: query }.to_json
    end.body
    resp.dig('data', 'viewer', 'zones', 0, 'httpRequestsAdaptiveGroups') || []
  end

  def self.all_suspicious_windows(rows:, legit_asns:, hours: nil)
    windows = DETECTION_CONFIGS.flat_map do |config|
      suspicious_windows(
        rows: rows,
        hours: hours || config[:window_length],
        legit_asns: legit_asns,
        window_length: config[:window_length],
        listed_from: config[:listed_from],
        threshold: config[:threshold]
      )
    end
    windows.sort_by { |w| -w[:start].to_i }
  end

  def self.suspicious_windows(rows:, hours:, legit_asns:, window_length:, listed_from:, threshold:) # rubocop:disable Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity -- came in over the limit: split it rather than add to it
    windows = []
    tz = TZInfo::Timezone.get(TIMEZONE)
    now = tz.to_local(Time.now.utc)
    # When clocks go back the hour repeats, so take the occurrence now is in
    window_start = tz.local_time(now.year, now.month, now.day, (now.hour / window_length) * window_length) do |periods|
      periods.find { |p| p.observed_utc_offset == now.utc_offset } || periods.first
    end - (hours * 3600)
    while window_start < now
      window_end = window_start + (window_length * 3600)

      window_rows = rows.select do |r|
        t = Time.parse(r.dig('dimensions', 'datetimeHour'))
        t >= window_start && t < window_end
      end

      by_asn = window_rows.group_by { |r| r.dig('dimensions', 'clientAsn') }.map do |asn, rs|
        { 'asn' => asn, 'description' => rs.first.dig('dimensions', 'clientASNDescription'), 'count' => rs.sum { |r| r['count'] } }
      end
      next window_start = window_end if window_start.hour < 6 || window_end > now

      baseline_count = by_asn.find { |r| r['asn'].to_s == BASELINE_ASN.to_s }&.dig('count') || 0
      next window_start = window_end if baseline_count < MIN_BASELINE_PER_HOUR * window_length

      filtered = by_asn.select do |r|
        r['asn'].to_s != BASELINE_ASN.to_s &&
          r['count'] > baseline_count * listed_from &&
          !legit_asns.include?(r['asn'].to_s) &&
          !skip_autoblock?(r['asn'], r['description'])
      end
      filtered = filtered.map { |r| r.merge('ratio' => r['count'].to_f / (baseline_count * threshold)) }.sort_by { |r| -r['count'] }

      windows << { start: window_start, end: window_end, baseline: baseline_count, window_length: window_length, listed_from: listed_from, threshold: threshold, asns: filtered } if filtered.any?
      window_start = window_end
    end
    windows.reverse!
    windows
  end

  def self.fetch_bot_classifications(asns)
    bot_pct = {}
    mutex = Mutex.new
    c = conn
    asns.map do |asn|
      Thread.new do
        response = c.get("/client/v4/radar/http/summary/bot_class?asn=#{asn}&dateRange=7d&format=json") do |req|
          req.headers['Authorization'] = "Bearer #{ENV['CLOUDFLARE_API_KEY']}"
        end.body
        summary = response.dig('result', 'summary_0') || {}
        bot = summary['bot']&.to_f
        human = summary['human']&.to_f
        mutex.synchronize { bot_pct[asn] = { bot: bot&.round(1), human: human&.round(1) } } if bot && human
      # One ASN Radar doesn't answer for is left unscored (so never autoblocked), rather than losing the others
      rescue Faraday::Error => e
        puts "[ASN] bot classification for #{asn} failed: #{e.class}: #{e.message}"
      end
    end.each(&:join)
    bot_pct
  end

  # failed lists the ASNs Radar didn't name (it timed out, answered an error such as a 429, 5xx or 404, or gave no
  # name), so autoblock can't tell they're a big company's. A country counts only when Radar is confident of it
  def self.fetch_asn_details(asns)
    countries = {}
    names = {}
    failed = []
    mutex = Mutex.new
    c = conn
    asns.uniq.map do |asn|
      Thread.new do
        response = c.get("/client/v4/radar/entities/asns/#{asn}") do |req|
          req.headers['Authorization'] = "Bearer #{ENV['CLOUDFLARE_API_KEY']}"
        end
        body = response.body
        details = body.dig('result', 'asn') if response.success? && body.is_a?(Hash) && body['success'] != false
        details = {} unless details.is_a?(Hash)
        if details['name'].blank?
          puts "[ASN] details for #{asn} failed: HTTP #{response.status} with no name"
          mutex.synchronize { failed << asn }
          next
        end

        country = details['country'] if details['confidenceLevel'].to_i >= 5
        mutex.synchronize do
          countries[asn] = country if country
          names[asn] = details['name']
        end
      rescue Faraday::Error => e
        puts "[ASN] details for #{asn} failed: #{e.class}: #{e.message}"
        mutex.synchronize { failed << asn }
      end
    end.each(&:join)
    { countries: countries, names: names, failed: failed }
  end

  # An ASN is a number: anything else would add its own clause to the rule's expression (e.g. 1) or (true)
  def self.asn?(asn)
    asn.to_s.match?(/\A\d+\z/)
  end

  def self.block!(asn)
    return unless asn?(asn)

    rule = fetch_rule
    return unless rule

    current = blocked_asns(rule)
    return true if current.include?(asn.to_s)

    new_expression = "#{rule['expression']} or (ip.src.asnum eq #{asn})"
    rule_updated?(update_rule!(rule, new_expression))
  end

  def self.unblock!(asn)
    return unless asn?(asn)

    rule = fetch_rule
    return unless rule

    remaining = blocked_asns(rule) - [asn.to_s]
    return if remaining.empty?

    new_expression = remaining.map { |a| "(ip.src.asnum eq #{a})" }.join(' or ')
    rule_updated?(update_rule!(rule, new_expression))
  end

  # Whether Cloudflare accepted a rule update, so an admin isn't told a block or unblock worked when it didn't
  def self.rule_updated?(response)
    response.is_a?(Hash) && response['success'] == true
  end

  def self.autoblock # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity -- came in over the limit: split it rather than add to it
    puts '[ASN autoblock] start'
    rule = nil
    rows = nil
    threads = [
      Thread.new { rule = fetch_rule },
      Thread.new { rows = fetch_analytics(hours: MAX_WINDOW_LENGTH) }
    ]
    threads.each(&:join)

    blocked = blocked_asns(rule)
    legit = legit_asns
    windows = all_suspicious_windows(rows: rows, legit_asns: legit)
    ratios = {}
    windows.each { |w| w[:asns].each { |r| ratios[r['asn'].to_s] = [ratios[r['asn'].to_s] || 0, r['ratio']].max } }
    candidates = ratios.keys - blocked

    bot_pct = nil
    asn_details = nil
    [
      Thread.new { bot_pct = fetch_bot_classifications(candidates) },
      Thread.new { asn_details = fetch_asn_details(candidates) }
    ].each(&:join)
    asn_countries = asn_details[:countries]
    asn_names = asn_details[:names]

    puts "[ASN autoblock] suspicious_windows=#{windows.size} candidate_asns=#{candidates.size} already_blocked=#{blocked.size}"
    puts "[ASN autoblock] candidates #{candidates.map { |a| "#{a} country=#{asn_countries[a] || 'unknown'}" }.join(', ')}"
    puts "[ASN autoblock] bot_classifications=#{bot_pct.size}"
    puts "[ASN autoblock] country_lookups=#{asn_countries.size}"
    scored = bot_pct.to_h do |asn, v|
      [asn, v.merge(ratio: ratios[asn].round(2), bar: autoblock_bot_bar(asn_countries[asn], ratios[asn]))]
    end
    puts "[ASN autoblock] scored #{scored.map { |asn, v| "#{asn}:#{v[:bot]}% bar=#{v[:bar]}% ratio=#{v[:ratio]}" }.join(', ')}"
    to_block = scored.select do |asn, v|
      next false if asn_details[:failed].include?(asn)
      next false if skip_autoblock?(asn, asn_names[asn])

      v[:bot] > v[:bar]
    end
    if to_block.empty?
      puts '[ASN autoblock] nothing to block (no candidate above its bot bar)'
      puts '[ASN autoblock] done'
      return
    end

    puts "[ASN autoblock] to_block=#{to_block.size} #{to_block.map { |asn, v| "#{asn}:#{v[:bot]}% country=#{asn_countries[asn] || 'unknown'}" }.join(', ')}"

    # Apply all blocks in a single API call
    new_expression = rule['expression']
    current = blocked_asns(rule)
    newly_blocked = []
    to_block.each do |asn, v|
      next if current.include?(asn.to_s)

      country = asn_countries[asn]
      new_expression = "#{new_expression} or (ip.src.asnum eq #{asn})"
      newly_blocked << [asn, v]
      puts "[ASN autoblock] blocked ASN #{asn} (#{v[:bot]}% bot, bar #{v[:bar]}% at #{v[:ratio]}× threshold, #{country || 'country unknown'})"
    end

    if new_expression == rule['expression']
      puts '[ASN autoblock] rule unchanged (new ASNs already in rule)'
    else
      response = update_rule!(rule, new_expression)

      raise "failed to update Cloudflare rule: #{response.dig('errors')}" unless response['success']

      puts '[ASN autoblock] Cloudflare rule updated'
    end

    newly_blocked.each { |asn, v| notify_asn_blocked(asn, v) }
    puts '[ASN autoblock] done'
  rescue StandardError => e
    puts "[ASN autoblock] error: #{e.class}: #{e.message}"
    ErrorReporting.capture_exception(e)
  end

  def self.notify_asn_blocked(asn, v)
    EmailHelper.send_to_founder(
      subject: "[ASN blocked] #{asn} (#{v[:bot]}% bot)",
      body_text: [
        "ASN #{asn} was automatically blocked due to suspicious bot traffic.",
        "It was #{v[:bot]}% bot, over a bar of #{v[:bar]}% at #{v[:ratio]}× its window's threshold.",
        "Review blocks at #{ENV['BASE_URI']}/stats/asns"
      ].join("\n")
    )
  end
end
