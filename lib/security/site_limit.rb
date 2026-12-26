# Caps how often requests that cost us money or work can be made, by everyone at once: an AI call, seconds of a web
# process, or an email in someone's own words to a stranger. One cap for everyone, not one per account or IP: accounts are easy to make, and an attacker's requests come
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
    # Tickets events' admins create for people who've never signed in, whose emails carry the admin's own words. The
    # busiest hour in the two years to December 2026 had 23
    tickets_to_newcomers: { limit: 100, period: 1.hour, what: "tickets were created by events' admins for people who've never signed in" },
    # Starting a Bluesky sign-in, or coming back from one, so a sign-in counts twice (OmniAuth::Strategies::Atproto).
    # Each can hold a web thread for 10 seconds, so at worst 10 hold 100 seconds of threads every 5 minutes: about
    # 33 seconds of a process with 3 threads. Few people use it (a handful a day at most), and this lets 5 sign in every
    # 5 minutes. A short period, so people it holds back can soon try again
    bluesky_sign_in: { limit: 10, period: 5.minutes, what: 'steps of signing in with Bluesky were taken' }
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
