# Caps how often a signed-in account can make requests that cost us money or work, like transcribing a voice note or splitting a Stripe CSV. It
# counts by account, not by IP: an attacker's requests come through residential proxies from many IPs, but they need
# an account to make them. Counts are kept in Rack::Attack's cache (Redis), in fixed windows; if Redis is down, nothing
# is limited
module AccountLimit
  LIMITS = {
    voice_note: { limit: 20, period: 1.hour },
    # Splitting a Stripe CSV can take seconds of a web process
    stripe_row_splitter: { limit: 10, period: 10.minutes },
    # Splitting a search's words among a listing's fields (SearchQuerySplitter), once for each new search
    precise_search: { limit: 60, period: 1.hour }
  }.freeze

  # Counts one more for the account, and says whether that's still within the limit
  def self.allow?(kind, account)
    limit = LIMITS.fetch(kind)
    Rack::Attack.cache.count("account:#{kind}:#{account.id}", limit[:period]) <= limit[:limit]
  end
end
