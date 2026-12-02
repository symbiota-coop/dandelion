require_relative '../test_config'

# What an account's privacy settings show, and to whom: the fields on its profile, the lists of what it's in, follows
# and who follows it, a private profile, the calendar key and the feedback summary
class AccountsPrivacyTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods

  XHR = { 'HTTP_X_REQUESTED_WITH' => 'XMLHttpRequest' }.freeze

  # An account that has signed in, so its profile is public, with every field on its profile filled in
  def profiled_account(**attrs)
    FactoryBot.create(:account, name: 'Robin Profile', has_signed_in: true, phone: '+447700900123', website: 'https://robin.example.com',
                                gender: 'Genderqueer', location: 'Stockholm', date_of_birth: Date.new(1990, 6, 15), **attrs)
  end

  # An event the facilitator ran alone, without an activity, with a review from someone with a public profile. They run
  # its organisation, as its sole admin is made an event's facilitator
  def facilitated_event_with_feedback(facilitator)
    organisation = FactoryBot.create(:organisation, name: 'Meadow Collective', account: facilitator)
    event = FactoryBot.create(:event, organisation: organisation, prices: [0])
    assert_equal [facilitator.id], event.event_facilitations.pluck(:account_id)
    reviewer = FactoryBot.create(:account, name: 'Rae Reviewer', has_signed_in: true)
    event.tickets.create!(account: reviewer, ticket_type: event.ticket_types.first, payment_completed: true)
    event.event_feedbacks.create!(account: reviewer, rating: 5)
    event
  end

  FEEDBACK_PAGES = %w[show_feedback feedback feedback_summary events].freeze

  def profile_row(label)
    find(:xpath, "//table//tr[td[1][normalize-space()='#{label}']]")
  end

  test 'email, phone and location start visible only to the people an account follows, and age only to the account' do
    account = FactoryBot.create(:account)
    assert_equal ['People I follow'] * 3, [account.email_privacy, account.phone_privacy, account.location_privacy]
    assert_equal 'Only me', account.date_of_birth_privacy
  end

  test "an account that never set its age's privacy shows its age only to itself, and isn't in others' birthdays" do
    # As an account from before age was hidden by default: no date of birth privacy stored
    account = profiled_account(name: 'Una Unset')
    account.unset(:date_of_birth_privacy)
    public_account = profiled_account(name: 'Pat Public', date_of_birth_privacy: 'Public')
    viewer = FactoryBot.create(:account)
    [account, public_account].each do |followee|
      Follow.create!(follower: viewer, followee: followee)
      Follow.create!(follower: followee, followee: viewer) # follows back, so even 'People I follow' would show it
    end

    [nil, viewer].each do |signed_in|
      signed_in ? sign_in(signed_in) : Capybara.reset_sessions!
      visit "/u/#{account.username}"
      assert page.has_content?('Una Unset')
      assert page.has_no_xpath?("//table//tr[td[1][normalize-space()='Age']]")
      visit "/u/#{public_account.username}"
      assert profile_row('Age').has_content?(public_account.age.to_s)
    end

    visit '/birthdays'
    assert page.has_content?('Pat Public')
    assert page.has_no_content?('Una Unset')
    visit '/'
    within(:xpath, "//div[contains(@class, 'card')][h3[normalize-space()='Upcoming birthdays']]") do # the newsfeed beside it says who followed whom
      assert page.has_content?('Pat Public')
      assert page.has_no_content?('Una Unset')
    end

    sign_in(account)
    visit "/u/#{account.username}"
    within(profile_row('Age')) do
      assert page.has_content?(account.age.to_s)
      assert page.has_link?('Only me')
    end
  end

  test "each field on a profile shows only to those its privacy lets see it: everyone, the people the account follows, or just them, and to admins" do
    account = profiled_account
    account.set(email_privacy: 'Only me', phone_privacy: 'Public', website_privacy: 'People I follow', gender_privacy: 'Only me',
                location_privacy: 'People I follow', date_of_birth_privacy: 'Only me', bio: 'I grow dandelions', bio_privacy: 'People I follow')
    followee = FactoryBot.create(:account)
    Follow.create!(follower: account, followee: followee)
    follower = FactoryBot.create(:account) # follows the account, which doesn't follow them back
    Follow.create!(follower: follower, followee: account)
    admin = FactoryBot.create(:account, admin: true)
    age = "#{account.age}"

    visit "/u/#{account.username}"
    assert page.has_content?('Robin Profile')
    assert profile_row('Phone').has_content?('+447700900123')
    %w[Email Website Gender Location Age].each { |label| assert page.has_no_xpath?("//table//tr[td[1][normalize-space()='#{label}']]") }
    assert page.has_no_content?('I grow dandelions')

    sign_in(follower)
    visit "/u/#{account.username}"
    assert page.has_content?('+447700900123')
    assert page.has_no_content?('robin.example.com')
    assert page.has_no_content?('Stockholm')
    assert page.has_no_content?(account.email)
    assert page.has_no_content?('I grow dandelions')

    sign_in(followee)
    visit "/u/#{account.username}"
    assert page.has_content?('robin.example.com')
    assert page.has_content?('Stockholm')
    assert page.has_content?('I grow dandelions')
    assert page.has_no_content?(account.email)
    assert page.has_no_content?('Genderqueer')

    [account, admin].each do |viewer|
      sign_in(viewer)
      visit "/u/#{account.username}"
      assert page.has_content?(account.email)
      assert page.has_content?('Genderqueer')
      assert profile_row('Age').has_content?(age)
    end
  end

  test "a field hidden from someone isn't in the profile page or its modal at all" do
    covers_route 'GET /u/:username'
    account = profiled_account
    account.set(email_privacy: 'Only me', phone_privacy: 'People I follow', gender_privacy: 'Only me', last_active: 1.day.ago, last_active_privacy: 'Only me',
                bio: 'I grow dandelions', bio_privacy: 'Only me')
    stranger = FactoryBot.create(:account)

    [nil, stranger].each do |viewer|
      viewer ? sign_in_with_rack(viewer) : clear_cookies
      [{}, XHR].each do |headers|
        get "/u/#{account.username}", {}, headers
        assert last_response.ok?
        assert_includes last_response.body, 'Robin Profile'
        [account.email, '+447700900123', 'Genderqueer', 'Last active', 'I grow dandelions'].each { |value| refute_includes last_response.body, value }
      end
    end
  end

  test "an account's organisations, local groups, activities and gatherings are hidden from signed-out visitors, even when public" do
    covers_route 'GET /u/:username/organisations'
    account = profiled_account(organisations_privacy: 'Public')
    organisation = FactoryBot.create(:organisation, name: 'Secret Society')
    account.organisationships.create!(organisation: organisation)
    assert(%i[organisations local_groups activities gatherings].all? { |p| Account.sensitive?(p) })
    assert(%i[email following followers].none? { |p| Account.sensitive?(p) })

    get "/u/#{account.username}"
    assert last_response.ok?
    refute_includes last_response.body, "/u/#{account.username}/organisations"
    get "/u/#{account.username}/organisations", {}, XHR
    assert_equal 403, last_response.status

    sign_in_with_rack(FactoryBot.create(:account))
    get "/u/#{account.username}"
    assert_includes last_response.body, "/u/#{account.username}/organisations"
    get "/u/#{account.username}/organisations", {}, XHR
    assert last_response.ok?
    assert_includes last_response.body, 'Secret Society'
  end

  test 'who an account follows, and who follows it, show only to those their privacy lets see them' do
    covers_route 'GET /u/:username/followers'
    covers_route 'GET /u/:username/following'
    account = profiled_account(following_privacy: 'People I follow', followers_privacy: 'Only me')
    followee = FactoryBot.create(:account, name: 'Fern Followee')
    Follow.create!(follower: account, followee: followee)
    follower = FactoryBot.create(:account, name: 'Felix Follower')
    Follow.create!(follower: follower, followee: account)

    clear_cookies
    get "/u/#{account.username}/following", {}, XHR
    assert_equal 403, last_response.status
    get "/u/#{account.username}/following"
    assert_equal '/accounts/sign_in', URI(last_response.location).path

    sign_in_with_rack(follower)
    get "/u/#{account.username}/following", {}, XHR
    assert_equal 403, last_response.status
    get "/u/#{account.username}/followers", {}, XHR
    assert_equal 403, last_response.status

    sign_in_with_rack(followee)
    get "/u/#{account.username}/following", {}, XHR
    assert last_response.ok?
    assert_includes last_response.body, 'Fern Followee'
    get "/u/#{account.username}/followers", {}, XHR
    assert_equal 403, last_response.status

    [account, FactoryBot.create(:account, admin: true)].each do |viewer|
      sign_in_with_rack(viewer)
      get "/u/#{account.username}/followers", {}, XHR
      assert last_response.ok?
      assert_includes last_response.body, 'Felix Follower'
    end
  end

  test "someone changes a field's privacy on their profile, and others then see it" do
    account = profiled_account
    sign_in(account)
    visit "/u/#{account.username}"
    within(profile_row('Phone')) do
      click_link 'People I follow'
      click_link 'Public'
      assert page.has_link?('Public')
    end
    assert_equal 'Public', account.reload.phone_privacy

    Capybara.reset_sessions!
    visit "/u/#{account.username}"
    assert profile_row('Phone').has_content?('+447700900123')
  end

  test "the privacy routes show and set only the signed-in account's own settings, and only its privacy settings" do
    covers_route 'GET /accounts/privacyable/:p', 'POST /accounts/set_privacyable/:p'
    account = profiled_account
    other = FactoryBot.create(:account)

    clear_cookies
    get '/accounts/privacyable/phone'
    assert_equal '/accounts/new', URI(last_response.location).path
    post '/accounts/set_privacyable/phone', level: 'Public'
    assert_equal '/accounts/new', URI(last_response.location).path

    sign_in_with_rack(account)
    # Naming another account changes nothing but the signed-in account's own setting
    post '/accounts/set_privacyable/phone', level: 'Public', account_id: other.id.to_s, username: other.username
    assert last_response.ok?
    assert_equal 'Public', account.reload.phone_privacy
    assert_equal 'People I follow', other.reload.phone_privacy
    get '/accounts/privacyable/phone', account_id: other.id.to_s
    assert_includes last_response.body, 'bi-globe-europe-africa'

    # Only the levels the menu offers: none would make the field public
    [{}, { level: 'Nobody' }].each do |params|
      post '/accounts/set_privacyable/email', params
      assert_equal 400, last_response.status
    end
    assert_equal 'People I follow', account.reload.email_privacy

    # Only privacy fields: p names one of Account.privacyables
    post '/accounts/set_privacyable/admin', level: 'Public'
    assert_equal 403, last_response.status
    get '/accounts/privacyable/admin'
    assert_equal 403, last_response.status
    assert_nil account.reload.attributes['admin_privacy']
  end

  test "a private profile says so to others, and its owner makes it public" do
    account = profiled_account(hidden: true)
    visit "/u/#{account.username}"
    assert page.has_content?('That profile is private')

    sign_in(account)
    visit "/u/#{account.username}"
    assert page.has_content?('Your profile is currently private and visible only to you')
    click_link 'Make my profile public'
    assert page.has_content?('Robin Profile')
    assert page.has_no_content?('Your profile is currently private')
    refute account.reload.hidden

    Capybara.reset_sessions!
    visit "/u/#{account.username}"
    assert page.has_content?('Robin Profile')
    assert page.has_no_content?('That profile is private')
  end

  test 'unhiding needs a signed-in account, and marks an account that never signed in as having signed in' do
    covers_route 'POST /accounts/unhide'
    account = FactoryBot.create(:account, hidden: true)
    other = FactoryBot.create(:account, hidden: true)

    clear_cookies
    post '/accounts/unhide'
    assert_equal '/accounts/new', URI(last_response.location).path

    sign_in_with_rack(account)
    account.set(has_signed_in: false, sign_ins_count: 0)
    post '/accounts/unhide', account_id: other.id.to_s
    account.reload
    assert_equal [false, true, 1], [account.hidden, account.has_signed_in, account.sign_ins_count]
    assert account.publicly_visible?
    assert other.reload.hidden
  end

  test 'replacing the calendar key ends the old feed URL, and needs a sign in code' do
    covers_route 'POST /accounts/ics_key'
    account = FactoryBot.create(:account)
    old_key = account.ensure_ics_key!

    account.generate_link_token!
    clear_cookies
    get '/accounts/edit', link_token: account.link_token
    assert last_response.ok?
    post '/accounts/ics_key'
    assert_equal '/accounts/sign_in_code', URI(last_response.location).path
    assert_equal old_key, account.reload.ics_key

    sign_in_with_rack(account)
    post '/accounts/ics_key'
    assert_equal '/accounts/api_key', URI(last_response.location).path
    new_key = account.reload.ics_key
    refute_equal old_key, new_key

    clear_cookies
    get '/events/my.ics', ics_key: old_key
    assert_equal 403, last_response.status
    get '/birthdays.ics', ics_key: old_key
    assert_equal 403, last_response.status
    get '/events/my.ics', ics_key: new_key
    assert last_response.ok?
    assert_includes last_response.body, 'BEGIN:VCALENDAR'
  end

  test 'only the account or an admin refreshes, removes or previews its feedback summary, and only admins more than once a day' do
    covers_route 'GET /u/:username/feedback_summary_email_preview'
    covers_route 'POST /u/:username/feedback_summary'
    covers_route 'POST /u/:username/feedback_summary/delete'
    account = profiled_account(feedback_summary: 'Wonderfully clear facilitator', feedback_summary_last_refreshed_at: 2.days.ago)
    stranger = FactoryBot.create(:account)

    [nil, stranger].each do |viewer|
      viewer ? sign_in_with_rack(viewer) : clear_cookies
      post "/u/#{account.username}/feedback_summary"
      assert last_response.redirect?
      post "/u/#{account.username}/feedback_summary/delete"
      assert last_response.redirect?
      get "/u/#{account.username}/feedback_summary_email_preview"
      assert last_response.redirect?
    end
    account.reload
    assert_nil account.feedback_summary_requested_at
    assert_equal 'Wonderfully clear facilitator', account.feedback_summary

    sign_in_with_rack(account)
    get "/u/#{account.username}/feedback_summary_email_preview"
    assert last_response.ok?
    post "/u/#{account.username}/feedback_summary", {}, XHR
    assert last_response.ok?
    assert account.reload.feedback_summary_requested_at
    account.set(feedback_summary_requested_at: nil, feedback_summary_last_refreshed_at: 1.hour.ago)
    post "/u/#{account.username}/feedback_summary"
    assert_nil account.reload.feedback_summary_requested_at

    admin = FactoryBot.create(:account, admin: true)
    sign_in_with_rack(admin)
    post "/u/#{account.username}/feedback_summary", {}, XHR
    assert account.reload.feedback_summary_requested_at
    post "/u/#{account.username}/feedback_summary/delete"
    assert_nil account.reload.feedback_summary
  end

  test "anyone reads an account's feedback summary, but only the account and admins are offered to refresh or remove it" do
    covers_route 'GET /u/:username/feedback_summary'
    account = profiled_account(feedback_summary: 'Wonderfully clear facilitator', feedback_summary_last_refreshed_at: 2.days.ago)

    [nil, FactoryBot.create(:account)].each do |viewer|
      viewer ? sign_in_with_rack(viewer) : clear_cookies
      get "/u/#{account.username}/feedback_summary"
      assert_includes last_response.body, 'Wonderfully clear facilitator'
      refute_includes last_response.body, 'Remove'
      refute_includes last_response.body, 'Refresh'
    end

    sign_in_with_rack(account)
    get "/u/#{account.username}/feedback_summary"
    assert_includes last_response.body, 'Remove'
    assert_includes last_response.body, 'Refresh'
  end

  test "the lists on a private profile are visible only to its own account" do
    account = profiled_account(hidden: true)
    Follow.create!(follower: account, followee: FactoryBot.create(:account, name: 'Fern Followee'))
    Follow.create!(follower: FactoryBot.create(:account, name: 'Felix Follower'), followee: account)
    account.organisationships.create!(organisation: FactoryBot.create(:organisation, name: 'Secret Society'))
    lists = %w[following followers organisations]

    [FactoryBot.create(:account), FactoryBot.create(:account, admin: true)].each do |viewer|
      sign_in_with_rack(viewer)
      lists.each do |list|
        get "/u/#{account.username}/#{list}", {}, XHR
        assert_equal 403, last_response.status, list
      end
    end

    sign_in_with_rack(account)
    lists.zip(['Fern Followee', 'Felix Follower', 'Secret Society']).each do |list, name|
      get "/u/#{account.username}/#{list}", {}, XHR
      assert last_response.ok?, list
      assert_includes last_response.body, name
    end
  end

  test "the birthdays feed has only the birthdays of public profiles the account may see, as the birthdays page does, and none whose age privacy was never set" do
    covers_route 'GET /birthdays'
    account = FactoryBot.create(:account)
    # Age is shown only to the account unless it chooses otherwise, so Pat chooses Public
    shown = { 'Pat Public' => { date_of_birth_privacy: 'Public' }, 'Fran Follows Back' => { date_of_birth_privacy: 'People I follow' } }
    hidden = { 'Olly Only Me' => { date_of_birth_privacy: 'Only me' }, 'Nat Not Following Back' => { date_of_birth_privacy: 'People I follow' },
               'Hal Hidden' => { hidden: true, date_of_birth_privacy: 'Public' }, 'Dee Default' => {} }
    shown.merge(hidden).each do |name, attrs|
      followee = FactoryBot.create(:account, name: name, has_signed_in: true, date_of_birth: Date.new(1990, 6, 15), **attrs)
      followee.unset(:date_of_birth_privacy) if attrs.empty? # as an account from before age was hidden by default
      Follow.create!(follower: account, followee: followee)
      Follow.create!(follower: followee, followee: account) if name == 'Fran Follows Back'
    end

    get '/birthdays.ics', ics_key: account.ensure_ics_key!
    assert last_response.ok?
    shown.each_key { |name| assert_includes last_response.body, "#{name}'s" }
    hidden.each_key { |name| refute_includes last_response.body, name }
  end

  test "a site admin sees the birthdays of everyone they follow whatever their age's privacy, but not of hidden profiles" do
    admin = FactoryBot.create(:account, admin: true)
    olly = profiled_account(name: 'Olly Only Me', date_of_birth_privacy: 'Only me')
    dee = profiled_account(name: 'Dee Default')
    dee.unset(:date_of_birth_privacy) # as an account from before age was hidden by default
    hal = profiled_account(name: 'Hal Hidden', hidden: true, date_of_birth_privacy: 'Public')
    [olly, dee, hal].each { |followee| Follow.create!(follower: admin, followee: followee) }
    assert_equal 'Only me', dee.reload.privacy_level(:date_of_birth)

    sign_in(admin)
    visit '/birthdays'
    assert page.has_content?('Olly Only Me')
    assert page.has_content?('Dee Default')
    assert page.has_no_content?('Hal Hidden')
    visit '/'
    within(:xpath, "//div[contains(@class, 'card')][h3[normalize-space()='Upcoming birthdays']]") do
      assert page.has_content?('Olly Only Me')
      assert page.has_content?('Dee Default')
      assert page.has_no_content?('Hal Hidden')
    end

    # Not an admin, following the same people, they see none of them, nor the card
    admin.set(admin: false)
    visit '/birthdays'
    assert page.has_content?('Birthdays')
    assert page.has_no_content?('Olly Only Me')
    assert page.has_no_content?('Dee Default')
    visit '/'
    assert page.has_css?('#newsfeed')
    assert page.has_no_content?('Upcoming birthdays')
  end

  test "a site admin's homepage lists a followed account's private February 29 birthday in a year without one" do
    admin = FactoryBot.create(:account, admin: true)
    leapling = profiled_account(name: 'Lee Leapling', date_of_birth: Date.new(1992, 2, 29), date_of_birth_privacy: 'Only me')
    Follow.create!(follower: admin, followee: leapling)
    travel_to Time.utc(2026, 11, 18, 12) do
      assert_nil leapling.reload.next_birthday # 2026 has no February 29

      sign_in(admin)
      visit '/'
      assert page.has_css?('#newsfeed')
      within(:xpath, "//div[contains(@class, 'card')][h3[normalize-space()='Upcoming birthdays']]") do
        assert page.has_link?('Lee Leapling')
      end
    end
  end

  test "an account's age and next birthday turn over on the viewer's date, not the server's" do
    account = FactoryBot.create(:account, date_of_birth: Date.new(1990, 6, 15))
    auckland = Time.find_zone!('Pacific/Auckland')
    # 8 a.m. on the birthday in Auckland, still 14 June in UTC
    travel_to auckland.local(2026, 6, 15, 8) do
      assert_equal Date.new(2026, 6, 14), Time.now.utc.to_date
      Time.use_zone(auckland) do
        assert_equal 36, account.age
        assert_equal Date.new(2026, 6, 15), account.next_birthday
        assert_equal 0, account.days_until_next_birthday
      end
      Time.use_zone('UTC') do
        assert_equal 35, account.age
        assert_equal 1, account.days_until_next_birthday
      end
    end
  end

  test "the feedback on a facilitator who hid their profile, and its embeds, are refused to others but not to them" do
    facilitator = profiled_account(name: 'Hana Hidden', hidden: true, feedback_summary: 'Wonderfully clear facilitator')
    facilitated_event_with_feedback(facilitator)

    [nil, FactoryBot.create(:account), FactoryBot.create(:account, admin: true)].each do |viewer|
      viewer ? sign_in_with_rack(viewer) : clear_cookies
      FEEDBACK_PAGES.each do |page|
        get "/u/#{facilitator.username}/#{page}", {}, XHR
        assert_equal 403, last_response.status, page
        get "/u/#{facilitator.username}/#{page}", minimal: 1
        assert last_response.redirect?, page
      end
    end

    sign_in_with_rack(facilitator)
    get "/u/#{facilitator.username}/show_feedback", {}, XHR
    assert_includes last_response.body, 'Rae Reviewer'
    get "/u/#{facilitator.username}/feedback", minimal: 1
    assert_includes last_response.body, 'Rae Reviewer'
    get "/u/#{facilitator.username}/feedback_summary", {}, XHR
    assert_includes last_response.body, 'Wonderfully clear facilitator'
    get "/u/#{facilitator.username}/events", minimal: 1
    assert last_response.ok?
  end

  test "an event page doesn't offer the feedback on a facilitator who hid their profile" do
    facilitator = profiled_account(name: 'Hana Hidden', hidden: true)
    event = facilitated_event_with_feedback(facilitator)

    visit "/e/#{event.slug}"
    assert page.has_content?('Feedback on Meadow Collective events')
    assert page.has_no_content?("Feedback on Hana Hidden's events")

    facilitator.set(hidden: false)
    visit "/e/#{event.slug}"
    assert page.has_content?("Feedback on Hana Hidden's events")
    assert page.has_content?('Rae Reviewer')
  end

  test "the feedback on a facilitator who never signed in stays public, with its embeds" do
    covers_route 'GET /u/:username/events'
    covers_route 'GET /u/:username/feedback'
    covers_route 'GET /u/:username/show_feedback'
    facilitator = FactoryBot.create(:account, name: 'Nev Never Signed In', feedback_summary: 'Wonderfully clear facilitator')
    assert facilitator.private?
    refute facilitator.hidden?
    facilitated_event_with_feedback(facilitator)

    get "/u/#{facilitator.username}/show_feedback", {}, XHR
    assert_includes last_response.body, 'Rae Reviewer'
    get "/u/#{facilitator.username}/feedback", minimal: 1
    assert_includes last_response.body, 'Rae Reviewer'
    get "/u/#{facilitator.username}/feedback_summary", {}, XHR
    assert_includes last_response.body, 'Wonderfully clear facilitator'
    get "/u/#{facilitator.username}/events", minimal: 1
    assert last_response.ok?
  end
end
