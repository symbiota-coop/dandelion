# Connecting Stripe accounts by OAuth, with Stripe's side of it faked
module StripeConnectHelpers
  def oauth_state(organisation, account, personal: false)
    prefix = personal ? 'stripe_connect_personal' : 'stripe_connect_org'
    TokenVerifier.generate("#{prefix}:#{organisation.id}:#{account.id}", expires_in: STRIPE_CONNECT_OAUTH_STATE_EXPIRES_IN, purpose: STRIPE_CONNECT_OAUTH_STATE_PURPOSE)
  end

  # Stripe's OAuth token endpoint answers with token_json, or says a code was spent once it's been traded (or is one of
  # spent), and the account it names with account_attributes, so no request reaches Stripe. Returns the codes the
  # block's requests traded: Stripe revokes the connection of a code it's sent twice, so none should be there twice.
  # on_trade runs while Stripe is waited on
  def stub_stripe_oauth(token_json: { 'stripe_user_id' => 'acct_new' }.to_json, account_attributes: { 'id' => 'acct_new' }, spent: [], on_trade: nil, &)
    codes = []
    connection = Object.new
    connection.define_singleton_method(:post) do |_url, params|
      fresh = !(codes + spent).include?(params[:code])
      codes << params[:code]
      on_trade&.call if fresh
      Struct.new(:success?, :status, :body).new(fresh, fresh ? 200 : 400, fresh ? token_json : { error: 'invalid_grant' }.to_json)
    end
    Faraday.stub(:new, ->(*) { connection }) do
      Stripe::Account.stub(:retrieve, account_attributes, &)
    end
    codes
  end
end
