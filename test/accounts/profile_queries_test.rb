require File.expand_path("#{File.dirname(__FILE__)}/../test_config.rb")

# What an account's profile, the nav and the stats pages read of accounts, from the models rather than their templates
class AccountProfileQueriesTest < ActiveSupport::TestCase
  def past_event(**attrs)
    FactoryBot.create(:event, organisation: @organisation, start_time: 2.months.ago, end_time: 2.months.ago + 1.hour, **attrs)
  end

  def buy_ticket(event, account)
    order = event.orders.create!(account: account, currency: event.currency, value: 0, payment_completed: true)
    order.tickets.create!(event: event, account: account, ticket_type: event.ticket_types.first, price: 0, payment_completed: true)
  end

  test 'ages: the youngest and oldest with a date of birth, and how many are in each decade or have none' do
    young = FactoryBot.create(:account, date_of_birth: 25.years.ago)
    old = FactoryBot.create(:account, date_of_birth: 61.years.ago)
    # Dates of birth forms refuse, from before the checks
    FactoryBot.create(:account).set(date_of_birth: 120.years.ago.to_date)
    FactoryBot.create(:account).set(date_of_birth: 1.year.from_now.to_date)
    FactoryBot.create(:account)

    assert_equal young, Account.youngest
    assert_equal old, Account.oldest
    assert_equal 4, Account.with_date_of_birth.count
    assert_equal 1, Account.without_date_of_birth.count
    assert_equal [young], Account.in_their(20).to_a
    assert_equal [old], Account.in_their(60).to_a
    assert_equal 0, Account.in_their(30).count
  end

  test 'genders count women and men in both spellings, anyone else, and those who said nothing' do
    %w[Woman Cis\ Woman Man].each { |gender| FactoryBot.create(:account, gender: gender) }
    FactoryBot.create(:account, gender: 'Non-binary')
    FactoryBot.create(:account)

    assert_equal({ women: 2, men: 1, other: 1, unknown: 1 }, Account.gender_counts)
  end

  test 'the demographics run on the accounts they are called on' do
    create_event
    attendee = FactoryBot.create(:account, gender: 'Woman', date_of_birth: 30.years.ago)
    FactoryBot.create(:account, gender: 'Woman', date_of_birth: 40.years.ago)
    buy_ticket(@event, attendee)

    assert_equal [attendee], @event.attendees.to_a
    assert_equal 1, @event.attendees.gender_counts[:women]
    assert_equal attendee, @event.attendees.oldest
  end

  test "a profile shows the organisations, local groups and activities they haven't hidden, and listed gatherings" do
    create_full_event_hierarchy
    account = FactoryBot.create(:account)
    hidden = FactoryBot.create(:organisation)
    @organisation.organisationships.create!(account: account)
    hidden.organisationships.create!(account: account, hide_membership: true)
    # Following the organisation joins its local group, as the account lives in its area
    @local_group.local_groupships.find_or_create_by!(account: account).set(hide_membership: true)
    @activity.activityships.create!(account: account)
    listed = FactoryBot.create(:gathering, :public)
    secret = FactoryBot.create(:gathering, privacy: 'secret')
    unlisted = FactoryBot.create(:gathering, :public, listed: false)
    [listed, secret, unlisted].each { |gathering| gathering.memberships.create!(account: account) }

    assert_equal [@organisation], account.shown_organisations.to_a
    assert_equal [], account.shown_local_groups.to_a
    assert_equal [@activity], account.shown_activities.to_a
    assert_equal [listed], account.listed_gatherings.to_a
  end

  test "upcoming events featuring them are the public future ones they or those they've starred facilitate" do
    create_organisation
    account = FactoryBot.create(:account)
    starred = FactoryBot.create(:account)
    unstarred = FactoryBot.create(:account)
    Follow.create!(follower: account, followee: starred, starred: true)
    Follow.create!(follower: account, followee: unstarred)
    own = create_event(as: :own)
    theirs = create_event(as: :theirs)
    others = create_event(as: :others)
    secret = create_event(as: :secret, secret: true)
    old = past_event
    own.event_facilitations.create!(account: account)
    theirs.event_facilitations.create!(account: starred)
    others.event_facilitations.create!(account: unstarred)
    [secret, old].each { |event| event.event_facilitations.create!(account: account) }

    assert_equal [own, theirs].map(&:id).sort, account.upcoming_events_featuring.pluck(:id).sort
  end

  test "past events attended count tickets bought, and past events facilitated count facilitations, not future ones" do
    create_organisation
    account = FactoryBot.create(:account)
    attended = past_event
    facilitated = past_event
    upcoming = create_event(as: :upcoming)
    buy_ticket(attended, account)
    buy_ticket(upcoming, account)
    facilitated.event_facilitations.create!(account: account)
    upcoming.event_facilitations.create!(account: account)

    assert_equal [attended], account.past_events_attended.to_a
    assert_equal [facilitated], account.past_events_facilitated.to_a
  end

  test 'follows? says whether they follow the account given' do
    follower = FactoryBot.create(:account)
    followee = FactoryBot.create(:account)
    Follow.create!(follower: follower, followee: followee)

    assert_equal true, follower.follows?(followee)
    assert_equal false, followee.follows?(follower)
  end

  test "the nav lists the organisations they follow, and the one they're on if it's saved, A to Z" do
    account = FactoryBot.create(:account)
    zebra = FactoryBot.create(:organisation, name: 'Zebra')
    aardvark = FactoryBot.create(:organisation, name: 'Aardvark')
    viewing = FactoryBot.create(:organisation, name: 'Middle')
    [zebra, aardvark].each { |organisation| organisation.organisationships.create!(account: account) }

    assert_equal [aardvark, zebra], account.nav_organisations
    assert_equal [aardvark, viewing, zebra], account.nav_organisations(viewing)
    assert_equal [aardvark, zebra], account.nav_organisations(Organisation.new(name: 'Unsaved'))
  end

  test "the carousel shows organisations with an image they show they follow or admin" do
    account = FactoryBot.create(:account)
    shown, hidden, admin, imageless = Array.new(4) { FactoryBot.create(:organisation) }
    [shown, hidden, admin].each { |organisation| organisation.set(image_uid: 'x.png') }
    shown.organisationships.create!(account: account)
    hidden.organisationships.create!(account: account, hide_membership: true)
    admin.organisationships.create!(account: account, hide_membership: true, admin: true)
    imageless.organisationships.create!(account: account)

    assert_equal [shown, admin].map(&:id).sort, account.carousel_organisations.pluck(:id).sort
  end

  test 'admin of another gathering looks only at gatherings other than this one' do
    account = FactoryBot.create(:account)
    here = FactoryBot.create(:gathering)
    elsewhere = FactoryBot.create(:gathering)
    here.memberships.create!(account: account, admin: true)

    assert_equal false, account.admin_of_another_gathering?(here)
    elsewhere.memberships.create!(account: account)
    assert_equal false, account.admin_of_another_gathering?(here)
    elsewhere.memberships.find_by(account: account).set(admin: true)
    assert_equal true, account.admin_of_another_gathering?(here)
  end

  test 'event stars by event, event drafts and recent facilitator feedback' do
    create_organisation
    account = FactoryBot.create(:account)
    starred = create_event(as: :starred)
    unstarred = create_event(as: :unstarred)
    star = starred.event_stars.create!(account: account)
    draft = account.drafts.create!(model: 'Event', name: 'Draft event', url: '/events/new', json: '{}')
    account.drafts.create!(model: 'Organisation', name: 'Draft organisation', url: '/o/new', json: '{}')
    starred.event_facilitations.create!(account: account)
    answered = starred.event_feedbacks.create!(account: FactoryBot.create(:account), answers: [%w[Q A]])
    starred.event_feedbacks.create!(account: FactoryBot.create(:account), answers: [%w[Q A]]).set(created_at: 2.years.ago)
    starred.event_feedbacks.create!(account: FactoryBot.create(:account))

    assert_equal({ starred.id => star }, account.event_stars_by_event([starred, unstarred]))
    assert_equal [draft], account.event_drafts.to_a
    assert_equal [answered], account.recent_event_feedbacks_as_facilitator.to_a
  end

  test 'walls of faces put those with an image first; online is active in the last five minutes' do
    with_image = FactoryBot.create(:account).tap { |account| account.set(has_image: true, image_uid: 'x.png') }
    without = FactoryBot.create(:account)
    with_image.set(last_active: 1.minute.ago)
    without.set(last_active: 10.minutes.ago)

    assert_equal [with_image, without], Account.images_first_shuffled
    assert_equal [with_image], Account.online.to_a
  end
end
