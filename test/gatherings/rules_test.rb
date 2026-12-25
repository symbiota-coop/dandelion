require_relative '../test_config'

# A gathering's rules, seen in the browser: what people can't do or see, and the limits on who gets in and what fills up.
# What each feature does is in the *_features_test.rb files
class GatheringRulesTest < ActiveSupport::TestCase
  include Capybara::DSL

  test 'members see no admin controls, and admin pages turn them away' do
    create_gathering(privacy: 'open')
    rota = @gathering.rotas.create!(name: 'Kitchen', account: @account)
    timetable = @gathering.timetables.create!(name: 'Workshops', account: @account)
    create_gathering_member(name: 'Other Member')
    @gathering.mapplications.create!(account: FactoryBot.create(:account, name: 'Keen Applicant'), status: 'pending')
    sign_in(create_gathering_member)

    visit gathering_path('/members')
    assert page.has_content? 'Other Member'
    assert page.has_no_link? 'Make admin'
    assert page.has_no_link? 'Remove'
    visit gathering_path("/rotas/#{rota.id}")
    assert page.has_content? 'Kitchen'
    assert page.has_no_field? placeholder: 'New role'
    assert page.has_no_link? 'Edit rota'
    visit gathering_path("/timetables/#{timetable.id}")
    assert page.has_link? 'Propose an activity'
    assert page.has_no_field? placeholder: 'New space'
    visit gathering_path('/options')
    assert page.has_link? 'Add an option'
    assert page.has_no_link? 'Add someone to an option'

    # Members see applications, to propose and support people, but only admins decide them
    visit gathering_path('/applications')
    assert page.has_content? 'Keen Applicant'
    assert page.has_link? 'Propose'
    assert page.has_no_link? 'Accept'
    assert page.has_no_link? 'Pause'

    visit gathering_path('/edit')
    assert page.has_current_path?(gathering_path, ignore_query: true)
  end

  test 'people who are not members are sent to join, to apply or away, by how private the gathering is' do
    covers_route 'GET /g/:slug/join'
    outsider = FactoryBot.create(:account)
    sign_in(outsider)
    { 'open' => '/join', 'closed' => '/apply' }.each do |privacy, path|
      create_gathering(privacy: privacy)
      visit gathering_path
      assert page.has_current_path?(gathering_path(path), ignore_query: true), privacy
    end
    create_gathering(privacy: 'secret')
    visit gathering_path
    assert page.has_current_path?('/', ignore_query: true)
    visit gathering_path('/apply')
    assert page.has_current_path?('/', ignore_query: true)
  end

  test 'an application is accepted straight away when no proposers are needed' do
    covers 'gatherings/magic-number@66775d'
    create_gathering(privacy: 'closed', fixed_threshold: 0)
    applicant = FactoryBot.create(:account)
    sign_in(applicant)
    visit gathering_path('/apply')
    click_button 'Apply'
    assert page.has_current_path?(gathering_path('/apply?accepted=true'))
    assert_equal 'accepted', @gathering.mapplications.find_by(account: applicant).status
    assert @gathering.memberships.find_by(account: applicant)
  end

  test "members aren't offered Propose until an application is the gathering's proposing delay old" do
    create_gathering(privacy: 'closed', fixed_threshold: 2, proposing_delay: 24)
    @gathering.mapplications.create!(account: FactoryBot.create(:account, name: 'New Applicant'), status: 'pending')
    @gathering.mapplications.create!(account: FactoryBot.create(:account, name: 'Older Applicant'), status: 'pending').set(created_at: 25.hours.ago)
    sign_in(create_gathering_member)

    visit gathering_path('/applications')
    within('tr', text: 'New Applicant') do
      assert page.has_content? 'Proposers accepted in'
      assert page.has_no_link? 'Propose'
    end
    within('tr', text: 'Older Applicant') do
      assert page.has_link? 'Propose'
      assert page.has_no_content? 'Proposers accepted in'
    end
  end

  test 'a proposer must fill in a reason when the gathering requires one' do
    create_gathering(privacy: 'closed', fixed_threshold: 2, require_reason_proposer: true)
    mapplication = @gathering.mapplications.create!(account: FactoryBot.create(:account, name: 'Keen Applicant'), status: 'pending')
    member = create_gathering_member
    sign_in(member)

    visit gathering_path('/applications')
    click_link 'Propose'
    reason = find_field(placeholder: 'Explain your decision (required)')
    assert reason[:required]
    click_button 'Submit'
    # The browser holds the form back until there's a reason
    assert page.has_field?(placeholder: 'Explain your decision (required)')
    assert_equal 0, mapplication.verdicts.count

    reason.fill_in with: 'I know them well'
    click_button 'Submit'
    assert page.has_link? 'Unpropose'
    assert_equal 'I know them well', mapplication.verdicts.find_by(account: member).reason
  end

  test 'a full gathering takes no more members, and a paused application waits' do
    covers_route 'GET /g/:slug/applications/paused'
    covers_route 'POST /g/:slug/mapplications/:id/process'
    create_gathering(privacy: 'closed', fixed_threshold: 0, member_limit: 1)
    applicant = FactoryBot.create(:account, name: 'Keen Applicant')
    sign_in(applicant)
    visit gathering_path('/apply')
    click_button 'Apply'
    assert page.has_current_path?(gathering_path('/apply?applied=true'))
    assert_nil @gathering.memberships.find_by(account: applicant)

    sign_in(@account)
    visit gathering_path('/applications')
    assert page.has_content? 'Keen Applicant'
    assert page.has_no_link? 'Accept'
    click_link 'Pause'
    # Moved off the applications to the paused ones
    assert page.has_content? 'Non-members can apply via'
    assert page.has_no_content? 'Keen Applicant'
    visit gathering_path('/applications/paused')
    assert page.has_content? 'Keen Applicant'
    assert page.has_link? 'Unpause'
  end

  test 'an application from someone already a member by another route can still be accepted, even when the gathering is full' do
    create_gathering(privacy: 'closed', fixed_threshold: 0, member_limit: 2)
    applicant = FactoryBot.create(:account, name: 'Keen Applicant')
    mapplication = @gathering.mapplications.create!(account: applicant, status: 'pending')
    # Since joined another way, as by a ticket to a linked event, filling the gathering
    membership = @gathering.memberships.create!(account: applicant, joined_by_ticket: true)

    sign_in(@account)
    visit gathering_path('/applications')
    assert page.has_content? 'Keen Applicant'
    click_link 'Accept'
    assert page.has_content? 'Non-members can apply via'
    assert page.has_no_content? 'Keen Applicant'
    assert_equal 'accepted', mapplication.reload.status
    assert_equal [membership.id], @gathering.memberships.and(account: applicant).pluck(:id)
    assert_equal mapplication.id, membership.reload.mapplication_id
  end

  test "a shift once taken, or marked not needed, can't be signed up for" do
    create_gathering(privacy: 'open')
    rota = @gathering.rotas.create!(name: 'Kitchen', account: @account)
    Role.create!(name: 'Cook', rota: rota)
    Rslot.create!(name: 'Morning', rota: rota)
    Rslot.create!(name: 'Evening', rota: rota)
    first = create_gathering_member(name: 'First Member')
    second = create_gathering_member(name: 'Second Member')

    sign_in(@account)
    visit gathering_path("/rotas/#{rota.id}")
    all("a[aria-label='Mark as not needed']").last.click
    assert page.has_css? "a[aria-label='Not needed: click to reopen']"

    sign_in(first)
    visit gathering_path("/rotas/#{rota.id}")
    assert page.has_css? '.visually-hidden', text: 'Not needed', visible: :all
    assert_equal 1, all("a[aria-label='Sign up']").count
    find("a[aria-label='Sign up']").click
    assert page.has_css? "img[alt='First Member']"

    sign_in(second)
    visit gathering_path("/rotas/#{rota.id}")
    assert page.has_css? "img[alt='First Member']"
    assert page.has_no_css? "a[aria-label='Sign up']"
    assert_nil rota.shifts.find_by(account: second)
  end
end
