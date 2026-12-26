require_relative '../test_config'
require_relative '../helpers/sign_in_helpers'

# Signing in and up with Google, Ethereum (SIWE) or Bluesky, and connecting providers
class AccountProviderSignInsTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include SignInHelpers

  ATPROTO_ALICE = 'did:plc:alice'.freeze

  ATPROTO_ALICE_PDS = 'https://pds.alice.test'.freeze

  ATPROTO_ALICE_AS = 'https://as.alice.test'.freeze

  ATPROTO_MALLORY = 'did:plc:mallory'.freeze

  ATPROTO_MALLORY_PDS = 'https://pds.mallory.test'.freeze

  ATPROTO_MALLORY_AS = 'https://as.mallory.test'.freeze

  test 'connecting a provider while signed in waits for confirmation' do
    covers_route 'GET /accounts/providers'
    covers_route 'POST /accounts/providers/confirm'
    account = FactoryBot.create(:account)
    sign_in(account)
    visit_omniauth_as(uid: 'google-uid-connect')
    assert page.has_content?('Connect the Google account')
    assert_empty account.reload.provider_links

    click_button 'Connect'
    assert page.has_content?('Connected!')
    assert_equal ['google-uid-connect'], account.reload.provider_links.map(&:provider_uid)
  end

  test 'cancelling a provider connection links nothing' do
    covers_route 'POST /accounts/providers/cancel'
    account = FactoryBot.create(:account)
    sign_in(account)
    visit_omniauth_as(uid: 'google-uid-cancel')
    click_button 'Cancel'
    assert page.has_current_path?('/accounts/providers')
    assert page.has_link?('Connect', href: '/auth/google_oauth2')
    assert_empty account.reload.provider_links
  end

  test 'confirming a provider connection after cancelling it links nothing' do
    account = FactoryBot.create(:account)
    sign_in_with_rack(account)
    omniauth_callback_as(uid: 'google-uid-cancel')
    post '/accounts/providers/cancel'
    post '/accounts/providers/confirm'
    assert_empty account.reload.provider_links
  end

  test 'connecting a provider asks a session that signed in with a password for a sign in code' do
    account = FactoryBot.create(:account)
    visit '/accounts/sign_in'
    fill_in 'Email', with: account.email
    fill_in 'Password', with: account.password
    click_button 'Sign in'
    assert page.has_content?('Signed in')

    visit_omniauth_as(uid: 'google-uid-unverified')
    assert page.has_content?('To connect Google, enter the code below, then connect it again.')
    enter_sign_in_code(account)
    assert page.has_current_path?('/accounts/providers')
    assert_empty account.reload.provider_links

    visit_omniauth_as(uid: 'google-uid-unverified')
    click_button 'Connect'
    assert page.has_content?('Connected!')
    assert_equal ['google-uid-unverified'], account.reload.provider_links.map(&:provider_uid)
  end

  test 'connecting a provider needs a sign in code from the last hour' do
    covers_route 'GET /accounts/sign_in_code'
    account = FactoryBot.create(:account)
    sign_in_with_password_via_rack(account)
    omniauth_callback_as(uid: 'google-uid-unverified')
    assert_equal '/accounts/sign_in_code', last_request.path
    post '/accounts/providers/confirm'
    assert_empty account.reload.provider_links
  end

  test 'a sign in code lets a session connect a provider for an hour' do
    account = FactoryBot.create(:account)
    signed_in_at = Time.now
    sign_in_with_rack(account)

    travel_to signed_in_at + 59.minutes do
      omniauth_callback_as(uid: 'google-uid-within-the-hour')
      assert_includes last_response.body, 'Connect the Google account'
      post '/accounts/providers/confirm'
      assert_equal ['google-uid-within-the-hour'], account.reload.provider_links.map(&:provider_uid)
    end

    travel_to signed_in_at + 61.minutes do
      omniauth_callback_as(uid: 'google-uid-after-the-hour')
      assert_equal '/accounts/sign_in_code', last_request.path
      post '/accounts/providers/confirm'
      assert_equal ['google-uid-within-the-hour'], account.reload.provider_links.map(&:provider_uid)
    end
  end

  test 'signing up with Google under its verified Gmail address confirms the email' do
    sign_up_with_google(email: 'alice.example@gmail.com')
    account = Account.find_by(email: 'alice.example@gmail.com')
    assert account.email_confirmed
    refute account.provider_links.find_by(provider: 'Google').before_email_confirmed
  end

  test 'signing up with Google under another domain\'s address leaves the email unconfirmed' do
    sign_up_with_google
    account = Account.find_by(email: 'alice-oauth@example.com')
    refute account.email_confirmed
    assert account.provider_links.find_by(provider: 'Google').before_email_confirmed
  end

  test 'signing up with Google under its Gmail address but another email leaves the email unconfirmed' do
    sign_up_with_google(email: 'alice.example@gmail.com', signup_email: 'someone-else@gmail.com')
    account = Account.find_by(email: 'someone-else@gmail.com')
    refute account.email_confirmed
    assert account.provider_links.find_by(provider: 'Google').before_email_confirmed
  end

  # The form after Google always says omniauth_signup, so only a hand-made request leaves it out
  test 'leftover omniauth session is not linked on a later signup' do
    start_omniauth_signup
    later = FactoryBot.build_stubbed(:account)
    post_new_account(later)

    created = Account.find_by(email: later.email.downcase)
    assert created
    assert_equal 0, created.provider_links.count
  end

  test 'visiting signup again drops an abandoned omniauth session' do
    start_omniauth_signup
    get '/accounts/new'
    assert_nil last_request.session['omniauth.auth']
    refute_includes last_response.body, 'name="omniauth_signup"'
  end

  test 'abandoned omniauth session is not linked after a later visit to signup' do
    visit_omniauth_as(uid: 'google-uid-1')
    assert page.has_content?("isn't yet connected to a Dandelion account")
    visit '/accounts/new'
    assert page.has_button?('Sign up')
    assert page.has_no_css?('input[name="omniauth_signup"]', visible: :all)

    later = FactoryBot.build_stubbed(:account)
    fill_signup_form(later)
    assert page.has_content?('Welcome to Dandelion!')

    created = Account.find_by(email: later.email.downcase)
    assert created
    assert_equal 0, created.provider_links.count
  end

  test 'omniauth signup form links the provider' do
    visit_omniauth_as(uid: 'google-uid-1')
    later = FactoryBot.build_stubbed(:account)
    fill_signup_form(later)
    assert page.has_content?('Welcome to Dandelion!')

    created = Account.find_by(email: later.email.downcase)
    assert created
    link = created.provider_links.find_by(provider: 'Google')
    assert link
    assert_equal 'google-uid-1', link.provider_uid
  end

  test 'omniauth session is kept across failed signup validation' do
    visit_omniauth_as(uid: 'google-uid-1')
    # Past the browser's own checks, but not the account's
    fill_in 'Full name', with: 'www.example.com'
    click_button 'Sign up'
    assert page.has_content?('Some errors prevented the account from being saved')

    later = FactoryBot.build_stubbed(:account)
    fill_signup_form(later)
    assert page.has_content?('Welcome to Dandelion!')

    created = Account.find_by(email: later.email.downcase)
    assert created
    assert created.provider_links.find_by(provider: 'Google', provider_uid: 'google-uid-1')
  end

  test 'omniauth leftover is cleared when signup email already exists' do
    existing = FactoryBot.create(:account)
    start_omniauth_signup
    post_new_account(FactoryBot.build_stubbed(:account, email: existing.email), omniauth_signup: '1')

    later = FactoryBot.build_stubbed(:account)
    post_new_account(later)

    created = Account.find_by(email: later.email.downcase)
    assert created
    assert_equal 0, created.provider_links.count
  end

  test 'siwe request phase renders a message bound to this site' do
    covers_route 'GET /accounts/ethereum'
    clear_cookies
    get '/auth/ethereum'
    follow_redirect!
    template = siwe_template_from(last_response)

    assert_includes template, "127.0.0.1:#{ENV['PORT']} wants you to sign in with your Ethereum account:"
    assert_includes template, "URI: #{ENV['BASE_URI']}/auth/ethereum/callback"
    assert_match(/^Nonce: [A-Za-z0-9]{17}$/, template)
    assert_includes template, 'Expiration Time:'
  end

  test 'siwe page sends a reload back for a fresh nonce' do
    clear_cookies
    get '/auth/ethereum'
    follow_redirect!
    assert last_response.ok?

    get '/accounts/ethereum'
    assert last_response.redirect?
    assert_equal '/auth/ethereum', URI(last_response.location).path
  end

  test 'siwe signs in an account whose wallet is linked, matching the address case-insensitively' do
    covers_route 'POST /auth/:provider/callback'
    key = OpenSSL::PKey::EC.generate('secp256k1')
    address = siwe_address(key)
    account = FactoryBot.create(:account)
    account.provider_links.create!(provider: 'Ethereum', provider_uid: address.downcase, omniauth_hash: { 'uid' => address.downcase })

    message, signature = siwe_start_and_sign(key)
    post '/auth/ethereum/callback', siwe_message: message, siwe_signature: signature

    assert last_response.redirect?
    assert_equal '/', URI(last_response.location).path
    assert_equal 1, account.reload.sign_ins.count
  end

  test 'siwe offers signup with a checksummed uid for an unknown wallet' do
    key = OpenSSL::PKey::EC.generate('secp256k1')
    message, signature = siwe_start_and_sign(key)
    post '/auth/ethereum/callback', siwe_message: message, siwe_signature: signature

    assert last_response.ok?
    assert_includes last_response.body, "isn't yet connected to a Dandelion account"
    assert_equal siwe_address(key), last_request.session['omniauth.auth']['uid']
  end

  test 'siwe accepts a browser form payload with CRLF newlines' do
    key = OpenSSL::PKey::EC.generate('secp256k1')
    message, signature = siwe_start_and_sign(key)
    post '/auth/ethereum/callback', siwe_message: message.gsub("\n", "\r\n"), siwe_signature: signature

    assert last_response.ok?
    assert_includes last_response.body, "isn't yet connected to a Dandelion account"
  end

  test 'siwe rejects a replayed signature' do
    key = OpenSSL::PKey::EC.generate('secp256k1')
    message, signature = siwe_start_and_sign(key)
    post '/auth/ethereum/callback', siwe_message: message, siwe_signature: signature
    assert last_response.ok?

    post '/auth/ethereum/callback', siwe_message: message, siwe_signature: signature
    assert_siwe_failure 'missing_nonce'
  end

  test 'siwe rejects a callback via GET' do
    key = OpenSSL::PKey::EC.generate('secp256k1')
    message, signature = siwe_start_and_sign(key)
    get '/auth/ethereum/callback', siwe_message: message, siwe_signature: signature
    assert_siwe_failure 'invalid_request'

    post '/auth/ethereum/callback', siwe_message: message, siwe_signature: signature
    assert_siwe_failure 'missing_nonce'
  end

  test 'siwe rejects a message other than the one issued, but for the address' do
    key = OpenSSL::PKey::EC.generate('secp256k1')
    {
      'a different nonce' => ->(message) { message.sub(/^Nonce: .*$/, "Nonce: #{Siwe.generate_nonce}") },
      'a different domain' => ->(message) { message.sub(/\A[^ ]+/, 'evil.example') },
      'a different URI' => ->(message) { message.sub(/^URI: .*$/, 'URI: https://evil.example/auth/ethereum/callback') },
      'a different chain' => ->(message) { message.sub(/^Chain ID: .*$/, 'Chain ID: 137') },
      'a later expiry' => ->(message) { message.sub(/^Expiration Time: .*$/, "Expiration Time: #{1.year.from_now.utc.iso8601}") },
      'no expiry' => ->(message) { message.sub(/\nExpiration Time: .*$/, '') }
    }.each do |change, forge|
      message, = siwe_start_and_sign(key)
      forged = forge.call(message)
      refute_equal message, forged, change
      post '/auth/ethereum/callback', siwe_message: forged, siwe_signature: siwe_sign(key, forged)
      assert_siwe_failure 'message_mismatch'
    end

    message, signature = siwe_start_and_sign(key)
    post '/auth/ethereum/callback', siwe_message: message, siwe_signature: signature
    assert_includes last_response.body, "isn't yet connected to a Dandelion account"
  end

  test 'siwe rejects the message issued once it has expired' do
    key = OpenSSL::PKey::EC.generate('secp256k1')
    message, signature = siwe_start_and_sign(key)
    travel_to(6.minutes.from_now) { post '/auth/ethereum/callback', siwe_message: message, siwe_signature: signature }
    assert_siwe_failure 'expired_message'

    message, signature = siwe_start_and_sign(key)
    travel_to(4.minutes.from_now) { post '/auth/ethereum/callback', siwe_message: message, siwe_signature: signature }
    assert_includes last_response.body, "isn't yet connected to a Dandelion account"
  end

  test 'siwe rejects a signature from a different wallet' do
    key = OpenSSL::PKey::EC.generate('secp256k1')
    other_key = OpenSSL::PKey::EC.generate('secp256k1')
    message, = siwe_start_and_sign(key)
    post '/auth/ethereum/callback', siwe_message: message, siwe_signature: siwe_sign(other_key, message)
    assert_siwe_failure 'invalid_signature'
  end

  test 'Bluesky sign-in pushes the authorization request and signs in the account connected to the DID' do
    covers_route 'GET /auth/:provider/callback'
    account = FactoryBot.create(:account)
    account.provider_links.create!(provider: 'Bluesky', provider_uid: ATPROTO_ALICE, omniauth_hash: { 'info' => { 'did' => ATPROTO_ALICE } })
    network = atproto_network
    with_atproto_network(network) do
      state = start_atproto_sign_in('@alice.test')
      location = URI(last_response.location)
      assert_equal "#{ATPROTO_ALICE_AS}/oauth/authorize", "#{location.scheme}://#{location.host}#{location.path}"
      assert_equal({ 'client_id' => AtprotoKeyManager.client_id, 'request_uri' => network[:par][:request_uri] }, Rack::Utils.parse_query(location.query))
      assert_equal 'alice.test', network[:par][:login_hint]
      get '/auth/atproto/callback', code: network[:par][:code], state: state, iss: ATPROTO_ALICE_AS
    end

    # The server's first PAR asked for a DPoP nonce, and the token request used the same DPoP key
    assert_equal 2, network[:requests].count("#{ATPROTO_ALICE_AS}/oauth/par")
    assert_equal 1, network[:requests].count("#{ATPROTO_ALICE_AS}/oauth/token")
    assert last_response.redirect?
    assert_equal '/', URI(last_response.location).path
    assert_equal account.id.to_s, last_request.session[:account_id]
    assert_nil last_request.session[OmniAuth::Strategies::Atproto::FLOW_KEY]
  end

  test 'Bluesky sign-in keeps the query strings of the authorization server endpoints' do
    account = FactoryBot.create(:account)
    account.provider_links.create!(provider: 'Bluesky', provider_uid: ATPROTO_ALICE, omniauth_hash: { 'info' => { 'did' => ATPROTO_ALICE } })
    network = atproto_network
    metadata_url = "#{ATPROTO_ALICE_AS}/.well-known/oauth-authorization-server"
    network[:http][metadata_url] = JSON.parse(network[:http][metadata_url]).merge(
      'authorization_endpoint' => "#{ATPROTO_ALICE_AS}/oauth/authorize?tenant=a",
      'pushed_authorization_request_endpoint' => "#{ATPROTO_ALICE_AS}/oauth/par?tenant=a",
      'token_endpoint' => "#{ATPROTO_ALICE_AS}/oauth/token?tenant=a"
    ).to_json
    with_atproto_network(network) do
      state = start_atproto_sign_in('alice.test')
      query = Rack::Utils.parse_query(URI(last_response.location).query)
      assert_equal({ 'tenant' => 'a', 'client_id' => AtprotoKeyManager.client_id, 'request_uri' => network[:par][:request_uri] }, query)
      get '/auth/atproto/callback', code: network[:par][:code], state: state, iss: ATPROTO_ALICE_AS
    end

    # The fake server refuses a DPoP proof whose htu has the query (RFC 9449 4.2)
    assert_includes network[:requests], "#{ATPROTO_ALICE_AS}/oauth/token?tenant=a"
    assert_equal account.id.to_s, last_request.session[:account_id]
  end

  test 'Bluesky discovery that fails after the handle resolves leaves no sign-in in the session' do
    network = atproto_network
    with_atproto_network(network) do
      start_atproto_sign_in('alice.test')
      assert_equal ATPROTO_ALICE, last_request.session[OmniAuth::Strategies::Atproto::FLOW_KEY]['did']

      # Each way discovery can fail once mallory.test has resolved to a DID
      [
        -> { network[:http]["#{ATPROTO_MALLORY_PDS}/.well-known/oauth-protected-resource"] = SsrfFilter::Error.new('private address') },
        -> { network[:http]["#{ATPROTO_MALLORY_PDS}/.well-known/oauth-protected-resource"] = 'not json' },
        -> { network[:http]["#{ATPROTO_MALLORY_PDS}/.well-known/oauth-protected-resource"] = Net::ReadTimeout.new },
        -> { network[:pds][ATPROTO_MALLORY] = DIDKit::APIError.new(atproto_response('', code: '500')) },
        -> { network[:par_error] = 'invalid_request' }
      ].each do |break_discovery|
        Rack::Attack.cache.store.clear # more steps than SiteLimit allows at once
        start_atproto_sign_in('alice.test')
        network.replace(atproto_network)
        break_discovery.call
        submit_atproto_form('mallory.test')

        assert_atproto_failure 'invalid_auth_server'
        assert_nil last_request.session[OmniAuth::Strategies::Atproto::FLOW_KEY]
      end
    end
  end

  test 'Bluesky callback is refused when the token DID names another authorization server' do
    account = FactoryBot.create(:account)
    account.provider_links.create!(provider: 'Bluesky', provider_uid: ATPROTO_ALICE, omniauth_hash: { 'info' => { 'did' => ATPROTO_ALICE } })
    network = atproto_network
    with_atproto_network(network) do
      # At request time alice's DID document pointed at mallory's PDS, whose authorization server then
      # issues a token for alice. The DID's own PDS, resolved on callback, names alice's server
      network[:pds][ATPROTO_ALICE] = ATPROTO_MALLORY_PDS
      network[:token_sub] = ATPROTO_ALICE
      state = start_atproto_sign_in('alice.test')
      assert_equal ATPROTO_MALLORY_AS, last_request.session[OmniAuth::Strategies::Atproto::FLOW_KEY]['issuer']
      network[:pds][ATPROTO_ALICE] = ATPROTO_ALICE_PDS
      get '/auth/atproto/callback', code: network[:par][:code], state: state, iss: ATPROTO_MALLORY_AS
    end

    assert_equal 1, network[:requests].count("#{ATPROTO_MALLORY_AS}/oauth/token")
    assert_atproto_failure 'invalid_issuer', "Token issuer is not the DID's authorization server"
    assert_nil last_request.session[:account_id]
  end

  test 'Bluesky callback is refused when the token DID is not the one the handle resolved to' do
    account = FactoryBot.create(:account)
    account.provider_links.create!(provider: 'Bluesky', provider_uid: ATPROTO_ALICE, omniauth_hash: { 'info' => { 'did' => ATPROTO_ALICE } })
    network = atproto_network
    network[:token_sub] = ATPROTO_ALICE # mallory's own server vouches for alice
    with_atproto_network(network) do
      state = start_atproto_sign_in('mallory.test')
      get '/auth/atproto/callback', code: network[:par][:code], state: state, iss: ATPROTO_MALLORY_AS
    end

    assert_atproto_failure 'invalid_did', 'Token sub is not the DID for this sign-in'
    assert_nil last_request.session[:account_id]
  end

  test 'Bluesky callback is refused with another issuer, another sign-in state, a refusal or a handle' do
    account = FactoryBot.create(:account)
    account.provider_links.create!(provider: 'Bluesky', provider_uid: ATPROTO_ALICE, omniauth_hash: { 'info' => { 'did' => ATPROTO_ALICE } })
    network = atproto_network
    with_atproto_network(network) do
      state = start_atproto_sign_in('alice.test')
      get '/auth/atproto/callback', code: network[:par][:code], state: state, iss: ATPROTO_MALLORY_AS
      assert_atproto_failure 'invalid_issuer'

      state = start_atproto_sign_in('alice.test')
      get '/auth/atproto/callback', code: network[:par][:code], state: state
      assert_atproto_failure 'invalid_issuer'

      Rack::Attack.cache.store.clear # more steps than SiteLimit allows at once
      # Only the latest sign-in's state is accepted, and only once
      earlier_state = start_atproto_sign_in('alice.test')
      state = start_atproto_sign_in('alice.test')
      get '/auth/atproto/callback', code: network[:par][:code], state: earlier_state, iss: ATPROTO_ALICE_AS
      assert_atproto_failure 'csrf_detected'
      get '/auth/atproto/callback', code: network[:par][:code], state: state, iss: ATPROTO_ALICE_AS
      assert_atproto_failure 'missing_did'

      state = start_atproto_sign_in('alice.test')
      get '/auth/atproto/callback', error: 'access_denied', state: state, iss: ATPROTO_ALICE_AS
      assert_atproto_failure 'access_denied'

      # A handle on the callback doesn't start discovery over
      state = start_atproto_sign_in('mallory.test')
      network[:token_sub] = ATPROTO_ALICE
      get '/auth/atproto/callback', code: network[:par][:code], state: state, iss: ATPROTO_MALLORY_AS, handle: 'alice.test'
      assert_atproto_failure 'invalid_did'
    end

    assert_nil last_request.session[:account_id]
  end

  test 'Bluesky callback is refused a token that is not DPoP-bound or lacks the atproto scope' do
    account = FactoryBot.create(:account)
    account.provider_links.create!(provider: 'Bluesky', provider_uid: ATPROTO_ALICE, omniauth_hash: { 'info' => { 'did' => ATPROTO_ALICE } })
    { { token_type: 'Bearer' } => 'Token is not DPoP-bound', { scope: 'transition:generic' } => 'Token lacks the atproto scope', {} => nil }.each do |token, error|
      clear_cookies
      network = atproto_network
      network[:token] = token
      with_atproto_network(network) do
        state = start_atproto_sign_in('alice.test')
        get '/auth/atproto/callback', code: network[:par][:code], state: state, iss: ATPROTO_ALICE_AS
      end
      if error
        assert_atproto_failure 'invalid_credentials', error
        assert_nil last_request.session[:account_id]
      else
        assert_equal account.id.to_s, last_request.session[:account_id]
      end
    end
  end

  test 'Bluesky callback without a code is refused before asking for a token' do
    network = atproto_network
    with_atproto_network(network) do
      state = start_atproto_sign_in('alice.test')
      get '/auth/atproto/callback', state: state, iss: ATPROTO_ALICE_AS
    end
    assert_atproto_failure 'invalid_credentials', 'Callback has no code'
    assert_not_includes network[:requests], "#{ATPROTO_ALICE_AS}/oauth/token"
  end

  test 'Bluesky sign-in is refused an unknown handle, a DID with no https PDS, or authorization server metadata that is not its own' do
    metadata_url = "#{ATPROTO_ALICE_AS}/.well-known/oauth-authorization-server"
    breakages = [
      ['unknown_handle', 'alice.test did not resolve to a DID', ->(network) { network[:handles].delete('alice.test') }],
      ['missing_pds', "#{ATPROTO_ALICE} has no PDS", ->(network) { network[:pds][ATPROTO_ALICE] = 'http://pds.alice.test' }],
      ['invalid_auth_server', 'Metadata issuer mismatch', lambda do |network|
        network[:http][metadata_url] = JSON.parse(network[:http][metadata_url]).merge('issuer' => ATPROTO_MALLORY_AS).to_json
      end],
      ['invalid_auth_server', 'Metadata has no https token_endpoint', lambda do |network|
        network[:http][metadata_url] = JSON.parse(network[:http][metadata_url]).merge('token_endpoint' => 'http://as.alice.test/oauth/token').to_json
      end]
    ]
    breakages.each do |key, error, break_network|
      network = atproto_network
      break_network.call(network)
      with_atproto_network(network) { submit_atproto_form('alice.test') }
      assert_atproto_failure key, error
      assert_nil last_request.session[OmniAuth::Strategies::Atproto::FLOW_KEY]
      assert_not_includes network[:requests], "#{ATPROTO_ALICE_AS}/oauth/par", error
    end

    # Unbroken, the same sign-in starts
    network = atproto_network
    with_atproto_network(network) { start_atproto_sign_in('alice.test') }
    assert_includes network[:requests], "#{ATPROTO_ALICE_AS}/oauth/par"
  end

  test 'Bluesky sign-in refuses what is not a handle or DID without looking it up' do
    network = atproto_network
    with_atproto_network(network) do
      ['', 'localhost', 'alice.test/../x', 'did:key:z6Mk'].each do |identifier|
        submit_atproto_form(identifier)
        assert_atproto_failure 'invalid_handle'
      end
    end
    assert_empty network[:requests]
  end

  # Whoever runs the authorization server can send the browser straight back as their identity, so only our form starts one
  test 'Bluesky sign-in is not started by a link or a form on another site' do
    network = atproto_network
    with_atproto_network(network) do
      get '/auth/atproto', handle: 'mallory.test'
      assert_atproto_failure 'invalid_request'

      clear_cookies
      post '/auth/atproto', handle: 'mallory.test'
      assert_atproto_failure 'authenticity_error'

      get '/accounts/sign_in'
      post '/auth/atproto', handle: 'mallory.test', authenticity_token: 'forged'
      assert_atproto_failure 'authenticity_error'
    end
    assert_nil last_request.session[OmniAuth::Strategies::Atproto::FLOW_KEY]
    assert_empty network[:requests]

    # Our own form starts it
    with_atproto_network(network) { start_atproto_sign_in('mallory.test') }
    assert_includes network[:requests], "#{ATPROTO_MALLORY_AS}/oauth/par"
  end

  test 'Bluesky sign-up names the Bluesky account it would connect' do
    network = atproto_network
    network[:profiles] = { ATPROTO_MALLORY => { 'handle' => 'mallory.test', 'displayName' => 'Mallory' } }
    with_atproto_network(network) do
      state = start_atproto_sign_in('mallory.test')
      get '/auth/atproto/callback', code: network[:par][:code], state: state, iss: ATPROTO_MALLORY_AS
    end
    assert last_response.ok?
    assert_includes last_response.body, "That Bluesky account, <strong>mallory.test</strong>, isn't yet connected to a Dandelion account"
    assert_equal ATPROTO_MALLORY, last_request.session['omniauth.auth']['info']['did']
  end

  test 'Bluesky sign-in gives up on a server that answers slowly, or with too much' do
    covers_route 'GET /auth/failure'
    dribble = lambda do |socket, start, text|
      socket.write start
      40.times { socket.write(text) && sleep(0.1) }
    end
    huge = http_reply(ActiveSupport::Gzip.compress('x' * 20.megabytes), 'Content-Encoding' => 'gzip')
    took_too_long = ['timeout', 'Bluesky sign-in took too long']
    {
      ->(socket, _) { dribble.call(socket, "HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n", ' ') } => took_too_long,
      ->(socket, _) { dribble.call(socket, "HTTP/1.1 200 OK\r\n", "X-Slow: 1\r\n") } => took_too_long,
      # Unread, as DIDKit takes any error to mean the handle has no DID
      ->(socket, _) { socket.write huge } => ['unknown_handle', 'alice.fake-handle.com did not resolve to a DID']
    }.each do |reply, failure|
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      with_atproto_server(reply, deadline: 0.5) { submit_atproto_form('alice.fake-handle.com') }
      assert_atproto_failure(*failure)
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2
    end
    follow_redirect!
    assert_includes last_response.body, 'There was a problem signing you in.'
  end

  test 'Bluesky replies are read up to the size limit and no further' do
    size = AtprotoOAuth::MAX_REPLY_BYTES
    replies = { '/fits' => http_reply('x' * size), '/over' => http_reply('x' * (size + 1)),
                '/zipped' => http_reply(ActiveSupport::Gzip.compress('x' * 20.megabytes), 'Content-Encoding' => 'gzip') }
    with_atproto_server(->(socket, request) { socket.write replies.fetch(URI(request[:url]).path) }) do
      assert_equal 'x' * size, AtprotoOAuth.fetch(:get, 'https://a.test/fits').body
      %w[/over /zipped].each do |path|
        error = assert_raises(AtprotoOAuth::Error) { AtprotoOAuth.fetch(:get, "https://a.test#{path}") }
        assert_includes error.message, "sent over #{size} bytes"
      end
    end
  end

  test 'Bluesky sign-in works start to finish over real requests' do
    did = 'did:web:alice.fake-handle.com'
    account = FactoryBot.create(:account)
    account.provider_links.create!(provider: 'Bluesky', provider_uid: did, omniauth_hash: { 'info' => { 'did' => did } })
    network = atproto_network.merge(token_sub: did)
    documents = network[:http].merge(
      'https://alice.fake-handle.com/.well-known/atproto-did' => did,
      'https://alice.fake-handle.com/.well-known/did.json' => {
        id: did, alsoKnownAs: ['at://alice.fake-handle.com'],
        service: [{ id: '#atproto_pds', type: 'AtprotoPersonalDataServer', serviceEndpoint: ATPROTO_ALICE_PDS }]
      }.to_json
    )
    client_key = OpenSSL::PKey::EC.generate('prime256v1')
    server = lambda do |socket, request|
      next socket.write(http_reply(documents.fetch(request[:url]))) if request[:verb] == 'GET'

      reply = atproto_token_endpoint(network, request[:url], { body: request[:body], headers: { 'DPoP' => request[:headers]['dpop'] } }, client_key)
      socket.write http_reply(reply.body, { 'DPoP-Nonce' => reply['DPoP-Nonce'] }, reply.code)
    end
    with_atproto_server(server, client_key: client_key) do
      state = start_atproto_sign_in('@alice.fake-handle.com')
      get '/auth/atproto/callback', code: network[:par][:code], state: state, iss: ATPROTO_ALICE_AS
    end
    assert_equal '/', URI(last_response.location).path
    assert_equal account.id.to_s, last_request.session[:account_id]
  end

  test 'a few Bluesky sign-ins are started at a time by everyone at once, and other ways of signing in still work' do
    covers_route 'GET /auth/failure'
    account = FactoryBot.create(:account)
    travel_to(Time.zone.at(((Time.now.to_i / 1.hour) * 1.hour) + 1.minute))
    network = atproto_network
    with_atproto_network(network) do
      SiteLimit::LIMITS[:bluesky_sign_in][:limit].times do
        clear_cookies
        start_atproto_sign_in('alice.test')
      end
      network[:requests].clear
      submit_atproto_form('alice.test')
      assert_atproto_failure 'bluesky_busy'
      assert_empty network[:requests]
      follow_redirect!
      assert_includes last_response.body, 'Too many people are signing in with Bluesky right now.'

      sign_in_with_password_via_rack(account)
      assert_equal account.id.to_s, last_request.session[:account_id]

      clear_cookies
      travel 5.minutes
      start_atproto_sign_in('alice.test')
    end
  end

  test 'coming back from Bluesky again and again with one kept cookie counts towards the limit' do
    travel_to(Time.zone.at(((Time.now.to_i / 1.hour) * 1.hour) + 1.minute))
    network = atproto_network.merge(token: { scope: 'other' }) # so that coming back never signs in
    with_atproto_network(network) do
      state = start_atproto_sign_in('mallory.test')
      kept = rack_mock_session.cookie_jar.to_hash
      come_back = lambda do
        clear_cookies
        kept.each { |name, value| set_cookie "#{name}=#{Rack::Utils.escape(value)}" }
        get '/auth/atproto/callback', code: network[:par][:code], state: state, iss: ATPROTO_MALLORY_AS
      end
      (SiteLimit::LIMITS[:bluesky_sign_in][:limit] - 1).times do
        come_back.call
        assert_atproto_failure 'invalid_credentials', 'Token lacks the atproto scope'
      end
      network[:requests].clear
      come_back.call
      assert_atproto_failure 'bluesky_busy'
      assert_empty network[:requests]
    end
  end

  private

  # What the stubbed network serves: handles to DIDs, DIDs to PDSs, and SsrfFilter's GET URLs to bodies (or errors).
  # Each authorization server's PAR and token endpoints are in with_atproto_network, and network[:token] overrides
  # fields of the token they give
  def atproto_network
    http = {}
    [[ATPROTO_ALICE_PDS, ATPROTO_ALICE_AS], [ATPROTO_MALLORY_PDS, ATPROTO_MALLORY_AS]].each do |pds, issuer|
      http["#{pds}/.well-known/oauth-protected-resource"] = { authorization_servers: [issuer] }.to_json
      http["#{issuer}/.well-known/oauth-authorization-server"] = {
        issuer: issuer, authorization_endpoint: "#{issuer}/oauth/authorize", token_endpoint: "#{issuer}/oauth/token",
        pushed_authorization_request_endpoint: "#{issuer}/oauth/par", require_pushed_authorization_requests: true,
        authorization_response_iss_parameter_supported: true, scopes_supported: %w[atproto]
      }.to_json
    end
    {
      handles: { 'alice.test' => ATPROTO_ALICE, 'mallory.test' => ATPROTO_MALLORY },
      pds: { ATPROTO_ALICE => ATPROTO_ALICE_PDS, ATPROTO_MALLORY => ATPROTO_MALLORY_PDS },
      http: http,
      requests: []
    }
  end

  def atproto_response(body, code: '200', headers: {})
    response = Net::HTTPResponse::CODE_TO_OBJ[code].new('1.1', code, '')
    headers.each { |name, value| response[name] = value }
    response.instance_variable_set(:@body, body)
    response.instance_variable_set(:@read, true)
    response
  end

  # A stubbed authorization server's PAR or token endpoint. Like a real one, it checks the client assertion is
  # signed with Dandelion's key for this server, asks for a DPoP nonce before accepting a proof, and gives the
  # token only for the code it issued, to the DPoP key and PKCE verifier the PAR used
  def atproto_token_endpoint(network, url, options, client_key)
    endpoint = url.split('?').first
    issuer = endpoint.delete_suffix('/oauth/par').delete_suffix('/oauth/token')
    form = Rack::Utils.parse_query(options[:body])
    JWT.decode(form['client_assertion'], client_key, true, algorithm: 'ES256', aud: issuer, verify_aud: true)
    jwk = JWT::JWK.import(JWT.decode(options[:headers]['DPoP'], nil, false)[1]['jwk'])
    proof = JWT.decode(options[:headers]['DPoP'], jwk.verify_key, true, algorithm: 'ES256')[0]
    nonce = "nonce-#{issuer}"
    reply = ->(body, code = '200') { atproto_response(body.to_json, code: code, headers: { 'DPoP-Nonce' => nonce }) }
    return reply.call({ error: 'use_dpop_nonce' }, '400') unless proof['nonce'] == nonce && proof['htu'] == endpoint && proof['htm'] == 'POST'

    thumbprint = JWT::JWK::Thumbprint.new(jwk).to_s
    if endpoint.end_with?('/oauth/par')
      return reply.call({ error: network[:par_error] }, '400') if network[:par_error]

      network[:par] = { issuer: issuer, thumbprint: thumbprint, challenge: form['code_challenge'], login_hint: form['login_hint'],
                        request_uri: "urn:ietf:params:oauth:request_uri:#{SecureRandom.hex(4)}", code: SecureRandom.hex(4) }
      reply.call({ request_uri: network[:par][:request_uri], expires_in: 60 }, '201')
    else
      par = network[:par]
      verified = par[:issuer] == issuer && par[:thumbprint] == thumbprint && form['code'] == par[:code] &&
                 Base64.urlsafe_encode64(Digest::SHA256.digest(form['code_verifier']), padding: false) == par[:challenge]
      return reply.call({ error: 'invalid_grant' }, '400') unless verified

      sub = network[:token_sub] || { ATPROTO_ALICE_AS => ATPROTO_ALICE, ATPROTO_MALLORY_AS => ATPROTO_MALLORY }[issuer]
      reply.call({ access_token: 'token', token_type: 'DPoP', expires_in: 3600, scope: 'atproto', sub: sub }.merge(network[:token] || {}))
    end
  end

  # Stubs DIDKit, SsrfFilter, Dandelion's client key and the profile lookup with network, so no request leaves the test.
  # The token's sub is network[:token_sub], or else the DID the sign-in's handle resolved to
  def with_atproto_network(network, &)
    fetch = ->(value) { value.is_a?(Exception) ? raise(value) : value }
    resolver = Object.new
    resolver.define_singleton_method(:resolve_handle) { |handle| network[:handles][handle] }
    resolver.define_singleton_method(:resolve_did) do |did|
      pds = fetch.call(network[:pds][did.to_s])
      Struct.new(:pds_endpoint).new(pds)
    end
    ssrf_get = lambda do |url, _options|
      network[:requests] << url
      atproto_response(fetch.call(network[:http].fetch(url) { raise SsrfFilter::Error, "unexpected request to #{url}" }))
    end
    client_key = OpenSSL::PKey::EC.generate('prime256v1')
    ssrf_post = lambda do |url, options|
      network[:requests] << url
      atproto_token_endpoint(network, url, options, client_key)
    end
    profile_client = Object.new
    profile_client.define_singleton_method(:get_profile) { |actor| network.fetch(:profiles, {})[actor] }

    DIDKit::Resolver.stub(:new, resolver) do
      SsrfFilter.stub(:get, ssrf_get) do
        SsrfFilter.stub(:post, ssrf_post) do
          AtprotoKeyManager.stub(:current_private_key, client_key) do
            AtprotoKeyManager.stub(:current_jwk, AtprotoKeyManager.build_jwk(client_key)) do
              AtprotoClient.stub(:new, profile_client, &)
            end
          end
        end
      end
    end
  end

  def http_reply(body, headers = {}, code = '200')
    lines = headers.merge('Content-Length' => body.bytesize, 'Connection' => 'close').map { |name, value| "#{name}: #{value}\r\n" }
    "HTTP/1.1 #{code} Reply\r\n#{lines.join}\r\n".b + body.b
  end

  # Sends the real DIDKit's and SsrfFilter's requests to a server on this machine, over http, as if its address were
  # public. Handles it resolves are under fake-handle.com, as DIDKit refuses .test
  def with_atproto_server(handler, client_key: OpenSSL::PKey::EC.generate('prime256v1'), deadline: OmniAuth::Strategies::Atproto.deadline, &block)
    server = TCPServer.new('127.0.0.1', 0)
    threads = []
    threads << Thread.new { loop { threads << Thread.new(server.accept) { |socket| serve_atproto_request(socket, handler) } } }
    send_here = lambda do |original|
      lambda do |url, options, &read|
        here = "http://127.0.0.1:#{server.addr[1]}#{URI(url).request_uri}"
        original.call(here, options.merge(scheme_whitelist: %w[http], headers: { 'X-Url' => url }.merge(options[:headers] || {})), &read)
      end
    end
    resolver = DIDKit::Resolver.new
    resolver.define_singleton_method(:resolve_handle_by_dns) { |_domain| nil }
    profile_client = Object.new
    profile_client.define_singleton_method(:get_profile) { |_actor| nil }
    stubs = [[SsrfFilter, :unsafe_ip_address?, false], [SsrfFilter, :get, send_here.call(SsrfFilter.method(:get))],
             [SsrfFilter, :post, send_here.call(SsrfFilter.method(:post))], [DIDKit::Resolver, :new, resolver],
             [AtprotoClient, :new, profile_client], [AtprotoKeyManager, :current_private_key, client_key],
             [AtprotoKeyManager, :current_jwk, AtprotoKeyManager.build_jwk(client_key)], [OmniAuth::Strategies::Atproto, :deadline, deadline]]
    stubs.reduce(block) { |run, (object, name, value)| -> { object.stub(name, value) { run.call } } }.call
  ensure
    threads&.each(&:kill)
    server&.close
  end

  def serve_atproto_request(socket, handler)
    verb = socket.gets.split.first
    headers = {}
    while (line = socket.gets.chomp).present?
      name, value = line.split(': ', 2)
      headers[name.downcase] = value
    end
    handler.call(socket, { verb: verb, url: headers['x-url'], headers: headers, body: socket.read(headers['content-length'].to_i) })
  rescue Errno::EPIPE, Errno::ECONNRESET
    nil # the app hung up, as it should on a reply it won't read
  ensure
    socket.close
  end

  # The sign-in failed with OmniAuth's message key, and with error's message if given
  def assert_atproto_failure(key, error = nil)
    assert last_response.redirect?
    location = URI(last_response.location)
    assert_equal '/auth/failure', location.path
    assert_equal key, Rack::Utils.parse_query(location.query)['message']
    assert_equal error, last_request.env['omniauth.error'].message if error
  end

  # Sends the sign in page's Bluesky form, with its authenticity_token, as the browser would
  def submit_atproto_form(handle)
    get '/accounts/sign_in'
    token = last_response.body[%r{<form[^>]*action="/auth/atproto"[^>]*method="post".*?name="authenticity_token" value="([^"]+)"}m, 1]
    assert token, "The sign in page's Bluesky form has no authenticity_token"
    post '/auth/atproto', handle: handle, authenticity_token: token
  end

  # Starts signing in with handle, returning the OAuth state it pushed to the authorization server
  def start_atproto_sign_in(handle)
    submit_atproto_form(handle)
    network_state = last_request.session[OmniAuth::Strategies::Atproto::FLOW_KEY]&.dig('state')
    assert network_state, "Sign-in with #{handle} didn't start: #{last_response.location}"
    network_state
  end

  def siwe_template_from(response)
    assert response.ok?
    match = response.body.match(/id="siwe_template" value="([^"]*)"/)
    assert match, 'siwe_template input not found'
    CGI.unescapeHTML(match[1])
  end

  def siwe_start_and_sign(key)
    clear_cookies
    get '/auth/ethereum'
    follow_redirect!
    message = siwe_template_from(last_response).sub(OmniAuth::Strategies::Ethereum::ADDRESS_PLACEHOLDER, siwe_address(key).downcase)
    [message, siwe_sign(key, message)]
  end

  def siwe_address(key)
    public_key = key.public_key.to_octet_string(:uncompressed)
    Siwe::Crypto.checksum_address("0x#{Siwe::Crypto.keccak256(public_key.byteslice(1, 64)).byteslice(-20, 20).unpack1('H*')}")
  end

  def siwe_sign(key, message)
    digest = Siwe::Crypto.eip191_hash(message)
    r, s = OpenSSL::ASN1.decode(key.dsa_sign_asn1(digest)).value.map { |v| v.value.to_i }
    address = siwe_address(key)
    [27, 28].each do |v|
      signature = "0x#{r.to_s(16).rjust(64, '0')}#{s.to_s(16).rjust(64, '0')}#{v.to_s(16)}"
      return signature if Siwe::Crypto.recover_address(message, signature) == address
    end
    flunk 'could not produce a recoverable signature'
  end

  def assert_siwe_failure(reason)
    assert last_response.redirect?, "expected a redirect to /auth/failure, got #{last_response.status}"
    location = URI(last_response.location)
    assert_equal '/auth/failure', location.path
    assert_includes Rack::Utils.parse_query(location.query)['message'], reason
  end
end
