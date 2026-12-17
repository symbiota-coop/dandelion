# Dandelion's Stripe Connect platform accounts. Organisations connect their own Stripe accounts to Dandelion's platform
# (OrganisationStripeConnect), and while Dandelion moves to a new platform account there are two:
#
# - the current one (STRIPE_SK, STRIPE_PK, STRIPE_CLIENT_ID, STRIPE_ENDPOINT_SECRET_CONNECT), which new connections go to
#   and which Dandelion's own sales (boosts, organisations' and accounts' payments) are made on
# - the legacy one (STRIPE_LEGACY_SK, STRIPE_LEGACY_PK, STRIPE_LEGACY_ENDPOINT_SECRET_CONNECT), which connections made
#   before the move stay on until their organisers reconnect
#
# Until STRIPE_LEGACY_SK is set there is one platform, STRIPE_SK's, and connections are recorded as on the legacy one,
# as that's what it becomes. STRIPE_LEGACY_CLOSED switches the legacy platform off: organisations still on it count as
# not connected, and its webhooks are refused
module StripePlatform
  LEGACY = 'legacy'.freeze
  CURRENT = 'current'.freeze
  # When the legacy platform stops taking payments, for organisers still on it (set STRIPE_LEGACY_CLOSED then)
  LEGACY_CLOSES_ON = Date.new(2027, 5, 31)

  def self.legacy_keys?
    ENV['STRIPE_LEGACY_SK'].present?
  end

  def self.legacy_closed?
    ENV['STRIPE_LEGACY_CLOSED'].present?
  end

  # Whether there are two platforms, or were and the legacy one has closed
  def self.split?
    legacy_keys? || legacy_closed?
  end

  # The platform a new connection is made on
  def self.connecting
    split? ? CURRENT : LEGACY
  end

  def self.secret_key(platform)
    platform == LEGACY && legacy_keys? ? ENV['STRIPE_LEGACY_SK'] : ENV['STRIPE_SK']
  end

  def self.publishable_key(platform)
    platform == LEGACY && legacy_keys? ? ENV['STRIPE_LEGACY_PK'] : ENV['STRIPE_PK']
  end

  def self.opts(platform, stripe_account: nil)
    StripeOpts.call(api_key: secret_key(platform), stripe_account: stripe_account)
  end

  # The secrets the Connect webhook's events may be signed with, one for each platform taking payments
  def self.connect_endpoint_secrets
    [ENV['STRIPE_ENDPOINT_SECRET_CONNECT'], (ENV['STRIPE_LEGACY_ENDPOINT_SECRET_CONNECT'] unless legacy_closed?)]
  end

  # The platforms with keys of their own, each counted apart (MonthlyContributionsCalculator)
  def self.with_keys
    legacy_keys? ? [CURRENT, LEGACY] : [CURRENT]
  end

  # An application fee, which only the platform that took it can see: tries the platform first, then the others
  def self.application_fee(id, first:)
    platforms = [first, *with_keys].uniq { |platform| secret_key(platform) }
    platforms.each_with_index do |platform, i|
      return Stripe::ApplicationFee.retrieve(id, opts(platform))
    rescue Stripe::InvalidRequestError
      raise if i == platforms.length - 1
    end
  end

  # Organisations connected to the legacy platform, which need to reconnect to the current one
  def self.legacy_organisations
    Organisation.and(:stripe_connect_json.ne => nil, :stripe_platform.ne => CURRENT)
  end
end
