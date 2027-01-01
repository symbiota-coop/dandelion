STRIPE_CONNECT_OAUTH_STATE_PURPOSE = 'stripe_connect'.freeze
# Long enough to set up a Stripe account on the way, which took some organisers about half an hour
STRIPE_CONNECT_OAUTH_STATE_EXPIRES_IN = 24.hours

Dandelion::App.helpers do
  def stripe_connect_link_expired_message
    t('helpers.stripe_connect_helper.link_expired')
  end

  def stripe_connect_oauth_url(organisation:, client_id:, personal: false)
    state = stripe_connect_oauth_state_for(organisation:, personal:)
    "https://connect.stripe.com/oauth/authorize?response_type=code&client_id=#{CGI.escape(client_id.to_s)}&scope=read_write&state=#{CGI.escape(state)}"
  end

  # Connecting waits a second or more on Stripe, during which a GET would leave people on Stripe's page, tapping Connect
  # again. So a GET, once the state and permissions are checked, halts here with a page that says it's connecting and
  # POSTs the code and state to the same path, and a POST carries on
  def stripe_connecting_page!
    return if request.post?

    halt erb(:stripe_connecting, layout: false)
  end

  # Connects the Stripe account that authorised code to record (an organisation, or a member's organisationship):
  # :connected, or if the code is spent or expired, :already_connected if the record has an account, as when the page is
  # loaded twice, or nil if not. The lock makes a second load wait for the first to save the account. Stripe revokes a
  # connection whose code it's sent twice, so a code is noted on the record before it's sent, and not sent again whatever
  # came of it
  def connect_stripe_account(record, api_key:, code:)
    code_digest = Digest::SHA256.hexdigest(code.to_s)
    RecordLock.hold(record) do
      next (:already_connected if record.stripe_connect_json) if record.reload.stripe_connect_code_digest == code_digest

      record.set(stripe_connect_code_digest: code_digest)
      stripe_connect_json = stripe_connect_token_exchange(client_secret: api_key, code: code)
      if stripe_connect_json
        stripe_user_id = JSON.parse(stripe_connect_json).fetch('stripe_user_id')
        stripe_account_json = Stripe::Account.retrieve(stripe_user_id, StripeOpts.call(api_key: api_key)).to_json
        record.set(stripe_connect_json: stripe_connect_json, stripe_account_json: stripe_account_json)
        :connected
      elsif record.stripe_connect_json
        :already_connected
      end
    end
  end

  # Trades an OAuth code for the account's Stripe connection JSON. Returns nil when the code is spent or expired (Stripe's
  # codes last a few minutes), which isn't a fault. Raises on any other failure
  def stripe_connect_token_exchange(client_secret:, code:)
    response = Faraday.new(request: { open_timeout: 5, timeout: 20 }) { |f| f.request :url_encoded }.post(
      'https://connect.stripe.com/oauth/token',
      client_secret:, code:, grant_type: 'authorization_code'
    )
    return response.body if response.success?

    stripe_error = begin
      JSON.parse(response.body)['error']
    rescue JSON::ParserError
      nil
    end
    return if stripe_error == 'invalid_grant'

    raise "Stripe OAuth token exchange failed with status #{response.status} (#{stripe_error || 'no error code'})"
  end

  # The organisation a state was minted for, if the current account minted it. Both flows bind the state to the account
  # that started them, so a state (or the callback URL carrying it) passed to someone else is refused, not completed with
  # whichever Stripe account the person who started it authorised
  def organisation_from_stripe_connect_oauth_state(token, personal: false)
    return unless current_account

    data = TokenVerifier.verify(token, purpose: STRIPE_CONNECT_OAUTH_STATE_PURPOSE)
    return unless data

    prefix, org_id, account_id = data.split(':', 3)
    return unless prefix == (personal ? 'stripe_connect_personal' : 'stripe_connect_org') && account_id == current_account.id.to_s

    Organisation.find(org_id)
  end

  private

  def stripe_connect_oauth_state_for(organisation:, personal:)
    options = {
      expires_in: STRIPE_CONNECT_OAUTH_STATE_EXPIRES_IN,
      purpose: STRIPE_CONNECT_OAUTH_STATE_PURPOSE
    }
    prefix = personal ? 'stripe_connect_personal' : 'stripe_connect_org'
    TokenVerifier.generate("#{prefix}:#{organisation.id}:#{current_account.id}", **options)
  end
end
