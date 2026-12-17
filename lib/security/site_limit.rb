# Caps how often requests that cost us money or work can be made, by everyone at once: an AI call, or seconds of a web
# process. One cap for everyone, not one per account or IP: accounts are easy to make, and an attacker's requests come
# through residential proxies from many IPs, but however they're spread, the cap bounds the cost. Someone who uses one up
# holds everyone else back until its window's over, so the first request past it emails the admins, who can raise it
# if it's real use. Counts are kept in Rack::Attack's cache (Redis), in fixed windows; if Redis is down, nothing is
# limited
module SiteLimit
  LIMITS = {
    # An OpenRouter transcription each
    voice_note: { limit: 60, period: 1.hour, what: 'voice notes were transcribed' },
    # Splitting a Stripe CSV can take seconds of a web process
    stripe_row_splitter: { limit: 20, period: 10.minutes, what: 'Stripe CSVs were split' },
    # An OpenRouter request each (SearchQuerySplitter), about $0.0001 to $0.0002 (Dec 2026), so at most about $13 a
    # month. Past it, searches take all their words as they are
    search_split: { limit: 100, period: 1.hour, what: 'searches were split by AI' }
  }.freeze

  # Counts one more, and says whether that's still within the limit. The first one past it emails the admins
  def self.allow?(kind)
    limit = LIMITS.fetch(kind)
    count = Rack::Attack.cache.count("site:#{kind}", limit[:period])
    alert(kind, limit) if count == limit[:limit] + 1
    count <= limit[:limit]
  end

  def self.alert(kind, limit)
    period = ActiveSupport::Duration.build(limit[:period].to_i).inspect
    Mailer.deliver(
      to: Account.and(admin: true),
      subject: "[Dandelion] #{kind} reached its limit",
      text: "#{limit[:limit]} #{limit[:what]} within #{period}, so more are refused until it's up.\n\n" \
            "If it's real use, raise SiteLimit::LIMITS[:#{kind}] (lib/security/site_limit.rb). " \
            'If not, someone is using it up, which costs at most the limit.'
    )
  rescue StandardError => e
    ErrorReporting.capture_exception(e)
  end
end
