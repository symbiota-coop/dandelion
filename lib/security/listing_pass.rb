# A signed cookie a browser gets with an event listing page it opens, so its filtered listing requests after that skip
# the organisation's budget for signed-out filtered listings (rack_attack_throttle.rb), which crawlers that keep no
# cookies use up. The crawler behind it, on residential proxies, came with a new IP and user agent each time, so never
# carried a cookie. A visitor's page loads its results by XHR, which carries the pass. One whose first request was
# turned away gets a pass with the busy page, so the page's reload gets through.
#
# Its own cookie rather than the session's: the session is SameSite=Lax, which browsers don't send inside another
# site's iframe, and organisations embed their listings that way (a partitioned cookie is kept per embedding site).
# Passes cost one page request to get, so a crawler that kept them would get through too: each pass has a budget of
# its own, and pass holders one per organisation, so even then listings stay bounded
module ListingPass
  COOKIE = 'listing_pass'.freeze
  PURPOSE = :listing_pass
  LIFETIME = 1.day
  ENV_KEY = 'dandelion.listing_pass'.freeze

  # The id of the valid pass the request carries, or nil. Verified once per request
  def self.id(env)
    env.fetch(ENV_KEY) do
      token = Rack::Utils.parse_cookies(env)[COOKIE]
      env[ENV_KEY] = (TokenVerifier.verify(token, purpose: PURPOSE) if token.present?)
    end
  end

  # Gives a page's response a pass, unless its request carries one
  def self.give(env, headers)
    return if id(env)
    return unless (token = TokenVerifier.generate(SecureRandom.hex(8), expires_in: LIFETIME, purpose: PURPOSE))

    Rack::Utils.set_cookie_header!(headers, COOKIE, cookie(token))
  end

  # Browsers only send a SameSite=None cookie that's Secure, so over plain HTTP in development and tests it's Lax
  def self.cookie(token)
    options = { value: token, path: '/', max_age: LIFETIME.to_i, httponly: true }
    if Padrino.env == :production
      options.merge(secure: true, same_site: :none, partitioned: true)
    else
      options.merge(same_site: :lax)
    end
  end
  private_class_method :cookie
end
