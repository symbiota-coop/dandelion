require_relative '../test_config'
require_relative '../helpers/sign_in_helpers'

# Site admins' sessions: a link in an email, which anyone the email is forwarded to can open, doesn't sign a site admin in,
# as a site admin has the admin pages and counts as an admin of every organisation and event
class AccountAdminSessionsTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include SignInHelpers

  def create_site_admin
    FactoryBot.create(:account, admin: true).tap do |admin|
      admin.set(email_confirmed: true)
      admin.generate_link_token!
    end
  end

  test "a site admin's emailed link doesn't sign them in, and they have the admin pages once they sign in with a code" do
    covers_route 'GET /stats/charts', 'GET /o/:slug/followers', 'POST /o/:slug/followers/csv', 'GET /e/:slug/edit'
    admin = create_site_admin
    create_event
    assert Organisation.admin?(@organisation, admin), 'Site admins count as admins of every organisation'

    get "/e/#{@event.slug}/edit", link_token: admin.link_token
    assert_redirected_to '/accounts/sign_in'
    follow_redirect!
    assert_includes last_response.body, 'Site admins sign in with a password or a sign in code rather than a link in an email'
    get '/accounts/edit'
    assert_redirected_to '/accounts/new'
    get '/stats/charts'
    assert_redirected_to '/accounts/sign_in'
    get "/o/#{@organisation.slug}/followers"
    assert_redirected_to "/o/#{@organisation.slug}"
    post "/o/#{@organisation.slug}/followers/csv"
    assert_equal 0, queued_jobs(:send_followers_csv).count

    sign_in_with_rack(admin)
    get '/stats/charts'
    assert last_response.ok?
    get "/o/#{@organisation.slug}/followers"
    assert last_response.ok?
    get "/e/#{@event.slug}/edit"
    assert last_response.ok?
    post "/o/#{@organisation.slug}/followers/csv", {}, 'HTTP_REFERER' => "http://example.org/o/#{@organisation.slug}/followers"
    assert_equal 1, queued_jobs(:send_followers_csv).count
  end

  test "an organisation's own admin is still signed in by an emailed link, and has its admin pages" do
    covers_route 'GET /o/:slug/followers'
    create_organisation
    assert_equal false, @account.admin?
    @account.set(email_confirmed: true)
    @account.generate_link_token!
    get "/o/#{@organisation.slug}/followers", link_token: @account.link_token
    assert last_response.ok?
    get '/accounts/edit'
    assert last_response.ok?
  end

  test 'a site admin already signed in stays signed in when they open their emailed link' do
    covers_route 'GET /stats/charts'
    admin = create_site_admin
    sign_in_with_rack(admin)
    get '/stats/charts', link_token: admin.link_token
    assert last_response.ok?
  end

  test "someone who isn't a site admin is still refused the admin pages, however they signed in" do
    covers_route 'GET /stats/charts'
    account = FactoryBot.create(:account)
    account.generate_link_token!
    get '/', link_token: account.link_token
    get '/accounts/edit'
    assert last_response.ok?, 'The link signs them in'
    get '/stats/charts'
    assert_redirected_to '/'

    sign_in_with_rack(account)
    get '/stats/charts'
    assert_redirected_to '/'
  end

  test 'a site admin signed in with a password or a sign in code goes straight to the admin pages' do
    covers_route 'GET /stats/charts'
    admin = create_site_admin
    sign_in_with_password_via_rack(admin)
    get '/stats/charts'
    assert last_response.ok?

    sign_in_with_rack(admin)
    get '/stats/charts'
    assert last_response.ok?
  end

  test "a site admin's session from a link opened before links stopped signing them in is signed out, and they sign in again" do
    covers_route 'GET /stats/charts', 'GET /e/:slug/edit', 'POST /o/:slug/followers/csv'
    admin = create_site_admin
    create_event
    # As a link signed a site admin in before: the session's account and token, but no set_up_account
    clear_cookies
    env 'rack.session', { 'account_id' => admin.id.to_s, 'session_token' => admin.session_token! }
    get '/stats/charts'
    assert_redirected_to '/accounts/sign_in'
    assert_nil last_request.session[:account_id], 'The session was signed out'
    get "/e/#{@event.slug}/edit"
    assert last_response.redirect?, 'Not the edit page'
    post "/o/#{@organisation.slug}/followers/csv"
    assert_equal 0, queued_jobs(:send_followers_csv).count

    # The same session, started by a password, a provider or a sign in code, carries on
    clear_cookies
    env 'rack.session', { 'account_id' => admin.id.to_s, 'session_token' => admin.session_token!, 'set_up_account' => true }
    get '/stats/charts'
    assert last_response.ok?
    get "/e/#{@event.slug}/edit"
    assert last_response.ok?

    # Signing in with a password from the signed out session starts one that has the admin pages
    clear_cookies
    env 'rack.session', { 'account_id' => admin.id.to_s, 'session_token' => admin.session_token! }
    post '/auth/account/callback', email: admin.email, password: admin.password
    get '/stats/charts'
    assert last_response.ok?
  end

  test "a site admin's session from before session tokens and the marker is signed out, while anyone else's is kept" do
    covers_route 'GET /accounts/edit'
    admin = create_site_admin
    clear_cookies
    env 'rack.session', { 'account_id' => admin.id.to_s }
    get '/accounts/edit'
    assert last_response.redirect?
    assert_nil last_request.session[:account_id]

    account = FactoryBot.create(:account)
    clear_cookies
    env 'rack.session', { 'account_id' => account.id.to_s }
    get '/accounts/edit'
    assert last_response.ok?
  end

  test 'an account made a site admin while signed in by an emailed link is signed out, and signs in again for the admin pages' do
    covers_route 'GET /stats/charts'
    account = FactoryBot.create(:account)
    account.set(email_confirmed: true)
    account.generate_link_token!
    get '/', link_token: account.link_token
    get '/accounts/edit'
    assert last_response.ok?, 'The link signs them in'

    account.set(admin: true)
    get '/stats/charts'
    assert_redirected_to '/accounts/sign_in'
    get '/accounts/edit'
    assert_redirected_to '/accounts/new'

    sign_in_with_rack(account)
    get '/stats/charts'
    assert last_response.ok?
  end

  test 'a site admin who opens an emailed link is asked to sign in, and is taken back to the page' do
    covers_route 'GET /o/:slug'
    admin = create_site_admin
    create_organisation
    visit "/o/#{@organisation.slug}?link_token=#{admin.link_token}"
    assert page.has_content?('Site admins sign in with a password or a sign in code rather than a link in an email')
    assert page.has_no_content?('Signed in via a link')

    fill_in 'Email', with: admin.email
    fill_in 'Password', with: admin.password
    click_button 'Sign in'
    assert page.has_current_path?("/o/#{@organisation.slug}")
    assert page.has_link?(href: "/o/#{@organisation.slug}/followers", visible: :all)
  end
end
