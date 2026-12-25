require_relative '../test_config'

# A gathering's pages, members, applications and newsfeed, used in the browser as its admin or a member would. What
# people can't do, and the limits on who gets in, are in rules_test.rb
class GatheringMemberFeaturesTest < ActiveSupport::TestCase
  include Capybara::DSL

  # A file the page would download, as text, fetched in the signed-in browser
  def download(path)
    page.evaluate_async_script('fetch(arguments[0]).then(r => r.text()).then(arguments[1])', path)
  end

  test "a gathering's pages load for its admin" do
    covers_route 'GET /g/:slug'
    covers_route 'GET /g/:slug/edit'
    covers_route 'GET /g/:slug/members'
    covers_route 'GET /g/:slug/applications'
    covers_route 'GET /g/:slug/options'
    covers_route 'GET /g/:slug/teams'
    covers_route 'GET /g/:slug/rotas'
    covers_route 'GET /g/:slug/timetables'
    covers_route 'GET /g/:slug/budget'
    covers_route 'GET /g/:slug/payments'
    covers_route 'GET /g/:slug/inventory'
    create_gathering(privacy: 'open')
    sign_in(@account)
    ['', '/edit', '/members', '/applications', '/options', '/teams', '/rotas', '/timetables', '/budget', '/payments', '/inventory'].each do |path|
      visit gathering_path(path)
      assert page.has_content?(@gathering.name), path
    end
  end

  test 'an admin adds a member and makes them an admin' do
    create_gathering(privacy: 'open')
    sign_in(@account)
    visit gathering_path('/members')
    click_link 'Add member'
    fill_in 'Email', with: 'added.person@example.com'
    click_button 'Add member'
    assert page.has_content? 'added.person'
    membership = @gathering.memberships.find_by(account: Account.find_by(email: 'added.person@example.com'))

    within("[data-pagelet-url='#{gathering_path("/membership_row/#{membership.id}")}']") { click_link 'Make admin' }
    assert page.has_link? 'Unadmin'
    assert membership.reload.admin
    within("[data-pagelet-url='#{gathering_path("/membership_row/#{membership.id}")}']") { click_link 'Unadmin' }
    assert page.has_link? 'Make admin'
    refute membership.reload.admin
  end

  test 'an admin filters the members list' do
    covers 'gatherings/member-filters@f9ffca'
    create_gathering(privacy: 'open')
    create_gathering_member(name: 'Wendy Woman', gender: 'Woman')
    create_gathering_member(name: 'Manfred Man', gender: 'Man')
    sign_in(@account)
    visit gathering_path('/members')
    assert page.has_content? 'Manfred Man'

    select 'Women (1)', from: 'gender'
    assert page.has_select? 'gender', selected: 'Women (1)'
    assert page.has_content? 'Wendy Woman'
    assert page.has_no_content? 'Manfred Man'

    check 'admin'
    assert page.has_checked_field? 'admin'
    assert page.has_no_content? 'Wendy Woman'

    select 'Any gender', from: 'gender'
    assert page.has_select? 'gender', selected: 'Any gender'
    assert page.has_content? @account.name
    assert page.has_no_content? 'Manfred Man'
  end

  test 'applying, and an admin proposing and accepting the application' do
    create_gathering(privacy: 'closed')
    applicant = FactoryBot.create(:account, name: 'Keen Applicant')
    sign_in(applicant)
    visit gathering_path('/apply')
    click_button 'Apply'
    assert page.has_current_path?(gathering_path('/apply'), ignore_query: true)
    assert @gathering.mapplications.find_by(account: applicant)

    sign_in(@account)
    visit gathering_path('/applications')
    assert page.has_content? 'Keen Applicant'
    click_link 'Propose'
    click_button 'Submit'
    assert page.has_link? 'Unpropose'
    click_link 'Accept'
    # Back on the applications, now without theirs
    assert page.has_content? 'Non-members can apply via'
    assert page.has_no_link? 'Accept'
    assert @gathering.memberships.find_by(account: applicant)
  end

  test 'an admin removes a member' do
    covers_route 'POST /g/:slug/memberships/:id/remove'
    create_gathering(privacy: 'open')
    member = create_gathering_member
    sign_in(@account)
    visit gathering_path('/members')
    within("[data-pagelet-url='#{gathering_path("/membership_row/#{@gathering.memberships.find_by(account: member).id}")}']") do
      click_link_and_confirm 'Remove'
    end
    assert page.has_content? 'Add member'
    assert page.has_no_content? 'Member Person'
    assert_nil @gathering.memberships.find_by(account: member)
  end

  test 'an admin deletes an application' do
    covers_route 'POST /g/:slug/mapplications/:id/destroy'
    create_gathering(privacy: 'closed')
    @gathering.mapplications.create!(account: FactoryBot.create(:account, name: 'Keen Applicant'), status: 'pending')
    sign_in(@account)
    visit gathering_path('/applications')
    click_link_and_confirm 'Delete'
    assert page.has_content? 'Non-members can apply via'
    assert page.has_no_content? 'Keen Applicant'
    assert_equal 0, @gathering.mapplications.count
  end

  test "the gathering's newsfeed shows what members do" do
    create_gathering(privacy: 'open')
    team = @gathering.teams.create!(name: 'Kitchen', account: @account)
    rota = @gathering.rotas.create!(name: 'Washing up', account: @account)
    Role.create!(name: 'Washer', rota: rota)
    Rslot.create!(name: 'Evening', rota: rota)
    member = create_gathering_member
    sign_in(member)
    visit gathering_path("/teams/#{team.id}")
    click_link 'Join'
    assert page.has_link? 'Leave team'
    visit gathering_path("/rotas/#{rota.id}")
    find("a[aria-label='Sign up']").click
    assert page.has_css? "img[alt='Member Person']"

    sign_in(@account)
    visit gathering_path
    assert page.has_content? 'Member Person joined the Kitchen team'
    assert page.has_content? 'Member Person signed up for a Washing up shift'
    assert page.has_content? 'created the rota Washing up'
  end

  test 'members export the member list, and admins the rota, as CSV' do
    covers_route 'GET /g/:slug/rotas/:id'
    create_gathering(privacy: 'open')
    rota = @gathering.rotas.create!(name: 'Kitchen', account: @account)
    role = Role.create!(name: 'Cook', rota: rota)
    rslot = Rslot.create!(name: 'Morning', rota: rota)
    member = create_gathering_member(email: 'member.person@example.com', phone: '+447700900123')
    @gathering.memberships.find_by(account: member).set(phone_shared_with: 'admins')
    Shift.create!(account: member, role: role, rslot: rslot, rota: rota)

    sign_in(member)
    visit gathering_path('/members')
    assert page.has_content? 'Member Person'
    members = download(gathering_path('/members.csv'))
    assert_includes members, 'Member Person'
    assert_includes members, 'member.person@example.com'

    sign_in(@account)
    visit gathering_path("/rotas/#{rota.id}")
    assert page.has_content? 'Kitchen'
    shifts = CSV.parse(download(gathering_path("/rotas/#{rota.id}.csv")))
    assert_equal ['', 'Cook'], shifts.first
    assert_equal ['Morning', 'Member Person +447700900123'], shifts.last
  end
end
