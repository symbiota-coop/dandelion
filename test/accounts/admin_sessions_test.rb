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

  # Changes the email at /accounts/email in the browser, and returns the path of the link in the confirmation email,
  # as Mailgun fills it in for the recipient
  def change_email_and_get_confirmation_path(new_email)
    visit '/accounts/email'
    fill_in 'New email', with: new_email
    email = recorded_email do
      click_button 'Change email'
      assert page.has_content?('Please click the link in the email we sent to confirm your new email address')
    end
    variables = email.variables[new_email]
    link = email.html[%r{href="([^"]*/confirm_email/[^"]*)"}, 1].gsub(/%recipient\.(\w+)%/) { variables[Regexp.last_match(1)] }
    URI(link).request_uri
  end

  test 'a site admin confirms their new email with the link, in the browser they changed it in' do
    covers_route 'GET /confirm_email/:link_token'
    admin = create_site_admin
    sign_in(admin)
    confirmation_path = change_email_and_get_confirmation_path('new-admin-address@example.com')
    refute admin.reload.email_confirmed?

    visit confirmation_path
    assert page.has_content?('Confirm that new-admin-address@example.com is your email address?')
    click_button 'Confirm my email address'
    assert page.has_content?('Your email address was confirmed.')
    assert admin.reload.email_confirmed?
  end

  test 'a site admin who opens their confirmation link signed out signs in, then confirms their email' do
    admin = create_site_admin
    sign_in(admin)
    confirmation_path = change_email_and_get_confirmation_path('new-admin-address@example.com')

    Capybara.reset_sessions!
    visit confirmation_path
    # The link still doesn't sign a site admin in
    assert page.has_content?('Site admins sign in with a password or a sign in code rather than a link in an email')
    assert page.has_no_content?('Signed in via a link')
    refute admin.reload.email_confirmed?

    fill_in 'Email', with: 'new-admin-address@example.com'
    fill_in 'Password', with: admin.password
    click_button 'Sign in'
    assert page.has_content?('Confirm that new-admin-address@example.com is your email address?')
    click_button 'Confirm my email address'
    assert page.has_content?('Your email address was confirmed.')
    assert admin.reload.email_confirmed?
  end

  test "a site admin's confirmation link doesn't confirm the email of someone else signed in" do
    admin = create_site_admin
    admin.set(email_confirmed: false)
    account = FactoryBot.create(:account)
    sign_in_with_password_via_rack(account)
    account.set(email_confirmed: false)

    get "/confirm_email/#{admin.link_token}"
    follow_redirect! while last_response.redirect?
    assert_includes last_response.body, "That confirmation link isn't valid"
    post '/accounts/confirm_email'
    follow_redirect! while last_response.redirect?
    refute admin.reload.email_confirmed?
    refute account.reload.email_confirmed?

    # Their own link, in the same browser, does
    account.generate_link_token!
    get "/confirm_email/#{account.link_token}"
    assert_includes last_response.body, "Confirm that <strong>#{account.email}</strong> is your email address?"
    post '/accounts/confirm_email'
    follow_redirect! while last_response.redirect?
    assert_includes last_response.body, 'Your email address was confirmed.'
    assert account.reload.email_confirmed?
  end
end
