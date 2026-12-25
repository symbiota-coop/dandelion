require_relative '../test_config'
require_relative '../helpers/gatherings_helpers'

# Joining a gathering and applying to one, how members decide applications, and whom new members follow. Joining and
# applying while signed out are in joining_test.rb
class GatheringApplicationsTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include GatheringsHelpers

  test 'verdict create rejects mapplication_id from params' do
    covers_route 'POST /g/:slug/mapplications/:id/verdicts/create'
    create_two_gatherings
    mapplication = @gathering.mapplications.create!(account: FactoryBot.create(:account), status: 'pending')
    other_mapplication = @other_gathering.mapplications.create!(account: FactoryBot.create(:account), status: 'pending')

    sign_in_with_rack(@account)
    post "/g/#{@gathering.slug}/mapplications/#{mapplication.id}/verdicts/create", verdict: { type: 'proposer', mapplication_id: other_mapplication.id }

    assert mapplication.verdicts.find_by(account: @account)
    refute other_mapplication.verdicts.find_by(account: @account)
  end

  # A new member of @gathering whose application its admin accepted
  def accepted_applicant
    FactoryBot.create(:account).tap do |account|
      assert @gathering.mapplications.create!(account: account, status: 'pending', processed_by: @account).accept
    end
  end

  test 'members added by someone else do not follow existing members' do
    create_gathering
    admin = @account
    added = FactoryBot.create(:account)
    @gathering.memberships.create! account: added, added_by: admin
    assert Follow.find_by(follower: admin, followee: added)
    assert_nil Follow.find_by(follower: added, followee: admin)

    applicant = accepted_applicant
    assert Follow.find_by(follower: applicant, followee: admin)
    assert Follow.find_by(follower: admin, followee: applicant)
    assert Follow.find_by(follower: applicant, followee: added)
    assert_nil Follow.find_by(follower: added, followee: applicant)
  end

  test 'applications submitted while signed out for an existing account do not make the account follow members' do
    covers_route 'GET /g/:slug/apply'
    covers_route 'POST /g/:slug/apply'
    create_gathering
    admin = @account
    @gathering.set(privacy: 'closed')
    victim = FactoryBot.create(:account)

    visit "/g/#{@gathering.slug}/apply"
    fill_in 'Full name', with: 'Anyone'
    fill_in 'Email', with: victim.email
    click_button 'Apply'
    assert page.has_current_path?("/g/#{@gathering.slug}/apply?applied=true")

    mapplication = @gathering.mapplications.find_by(account: victim)
    assert mapplication.submitted_signed_out
    mapplication.verdicts.create!(type: 'proposer', account: admin)
    mapplication.accept
    assert @gathering.memberships.find_by(account: victim).added_without_applying
    assert Follow.find_by(follower: admin, followee: victim)
    assert_nil Follow.find_by(follower: victim, followee: admin)
  end

  test 'members added by someone else after applying follow existing members' do
    create_gathering
    admin = @account
    applicant = FactoryBot.create(:account)
    @gathering.mapplications.create! account: applicant, status: 'pending'
    @gathering.memberships.create! account: applicant, added_by: admin
    assert Follow.find_by(follower: applicant, followee: admin)
    assert Follow.find_by(follower: admin, followee: applicant)
  end

  test 'members added by someone else still do not follow new members after the adder deletes their account' do
    create_gathering
    adder = FactoryBot.create(:account)
    @gathering.memberships.create! account: adder
    added = FactoryBot.create(:account)
    @gathering.memberships.create! account: added, added_by: adder
    adder.destroy
    assert_nil @gathering.memberships.find_by(account: added).added_by_id

    applicant = accepted_applicant
    assert Follow.find_by(follower: @account, followee: applicant)
    assert_nil Follow.find_by(follower: added, followee: applicant)
  end

  test 'buying a ticket to an event adds the buyer to its gathering' do
    covers 'gatherings/ticket-buyers-join-gathering@9cd984'
    create_gathering
    create_event(prices: [10], gathering: @gathering)
    buyer = FactoryBot.create(:account)
    order = @event.orders.create!(account: buyer, currency: @event.currency, value: 10, payment_completed: false)
    order.tickets.create!(event: @event, account: buyer, ticket_type: @event.ticket_types.first, price: 10)
    refute @gathering.memberships.find_by(account: buyer)

    order.payment_completed!
    assert @gathering.memberships.find_by(account: buyer)
  end

  test "ticket buyers added to a gathering don't follow its members, nor are followed by them or by whoever is let in later" do
    covers 'gatherings/ticket-buyers-dont-follow-members@8dfe17'
    create_gathering
    create_event(prices: [10], gathering: @gathering)
    buyer = FactoryBot.create(:account, phone: '+44 7700 900000', phone_privacy: 'People I follow')
    order = @event.orders.create!(account: buyer, currency: @event.currency, value: 10, payment_completed: false)
    order.tickets.create!(event: @event, account: buyer, ticket_type: @event.ticket_types.first, price: 10)

    order.payment_completed!
    membership = @gathering.memberships.find_by(account: buyer)
    assert membership.added_without_applying
    refute Follow.find_by(follower: buyer, followee: @account)
    # So the gathering's admin isn't in their network, and doesn't see their 'People I follow' details
    refute buyer.network.find(@account.id)

    # Nor does the buyer see the members', whenever they joined
    applicant = accepted_applicant
    assert Follow.find_by(follower: applicant, followee: @account)
    assert_equal [], buyer.follower_ids

    # An applicant who buys a ticket is let in once their application is accepted, not before
    applicant = FactoryBot.create(:account)
    mapplication = @gathering.mapplications.create!(account: applicant, status: 'pending')
    order = @event.orders.create!(account: applicant, currency: @event.currency, value: 10, payment_completed: false)
    order.tickets.create!(event: @event, account: applicant, ticket_type: @event.ticket_types.first, price: 10)
    order.payment_completed!
    assert @gathering.memberships.find_by(account: applicant)
    assert_equal [[], []], [applicant.follower_ids, applicant.network_ids]
    mapplication.set(processed_by_id: @account.id)
    assert mapplication.accept
    assert_includes applicant.follower_ids, @account.id
    assert_includes applicant.network_ids, @account.id
    refute_includes applicant.network_ids, buyer.id
  end

  test 'anyone with the link can join an open gathering' do
    covers 'gatherings/video-access-modes@f478bb', 'gatherings/access-modes@d37537'
    create_gathering(privacy: 'open')
    joiner = FactoryBot.create(:account)
    sign_in(joiner)

    visit "/g/#{@gathering.slug}"
    assert page.has_current_path?("/g/#{@gathering.slug}/join", ignore_query: true)
    visit "/g/#{@gathering.slug}/apply"
    assert page.has_current_path?("/g/#{@gathering.slug}/join", ignore_query: true)

    click_button 'Join'
    assert page.has_link? 'Leave gathering'
    assert @gathering.memberships.find_by(account: joiner)
  end

  test 'people must apply to join a gathering that takes applications, answering its questions' do
    covers 'gatherings/video-access-modes@f478bb', 'gatherings/video-application-questions@b04aab', 'gatherings/access-modes@d37537', 'gatherings/application-questions@2b6bb5'
    create_gathering(privacy: 'closed', application_questions: "Why do you want to come?\nWhat will you bring?")
    applicant = FactoryBot.create(:account)
    sign_in(applicant)

    visit "/g/#{@gathering.slug}"
    assert page.has_current_path?("/g/#{@gathering.slug}/apply", ignore_query: true)
    assert page.has_content? 'Why do you want to come?'
    assert page.has_content? 'What will you bring?'
    find('textarea[name="answers[0]"]').fill_in(with: 'To learn')
    find('textarea[name="answers[1]"]').fill_in(with: 'Soup')
    click_button 'Apply'
    assert page.has_current_path?("/g/#{@gathering.slug}/apply?applied=true")

    mapplication = @gathering.mapplications.find_by(account: applicant)
    assert_equal 'pending', mapplication.status
    assert_equal [['Why do you want to come?', 'To learn'], ['What will you bring?', 'Soup']], mapplication.answers
    refute @gathering.memberships.find_by(account: applicant)
  end

  test 'people cannot join a gathering that takes applications through the join route' do
    covers 'gatherings/access-modes@d37537'
    covers_route 'POST /g/:slug/join'
    create_gathering(privacy: 'closed')
    applicant = FactoryBot.create(:account)
    sign_in_with_rack(applicant)

    post "/g/#{@gathering.slug}/join"
    refute @gathering.memberships.find_by(account: applicant)
  end

  test 'nobody can join or apply to an invitation-only gathering through its routes' do
    covers 'gatherings/video-access-modes@f478bb', 'gatherings/access-modes@d37537'
    create_gathering(privacy: 'secret')
    outsider = FactoryBot.create(:account)
    sign_in_with_rack(outsider)

    # Being sent away from its pages is in rules_test.rb
    post "/g/#{@gathering.slug}/join"
    post "/g/#{@gathering.slug}/apply"
    assert_equal 403, last_response.status
    refute @gathering.memberships.find_by(account: outsider)
    refute @gathering.mapplications.find_by(account: outsider)
  end

  test 'all members can see and propose applicants' do
    covers 'gatherings/video-propose@686842', 'gatherings/members-see-and-vote@d114df'
    covers_route 'GET /g/:slug/mapplication_row/:id'
    create_gathering(privacy: 'closed', fixed_threshold: 2)
    member = create_gathering_member
    applicant = FactoryBot.create(:account, name: 'Applicant Person')
    mapplication = @gathering.mapplications.create!(account: applicant, status: 'pending')

    sign_in(member)
    visit "/g/#{@gathering.slug}/applications"
    assert page.has_content? 'Applicant Person'
    click_link 'Propose'
    click_button 'Submit'
    assert page.has_link? 'Unpropose'
    assert mapplication.verdicts.proposers.find_by(account: member)
  end

  test 'non-members cannot see or vote on applications' do
    covers 'gatherings/members-see-and-vote@d114df'
    covers_route 'GET /g/:slug/applications'
    create_gathering(privacy: 'closed', fixed_threshold: 2)
    mapplication = @gathering.mapplications.create!(account: FactoryBot.create(:account), status: 'pending')
    outsider = FactoryBot.create(:account)

    sign_in_with_rack(outsider)
    get "/g/#{@gathering.slug}/applications"
    assert last_response.redirect?
    post "/g/#{@gathering.slug}/mapplications/#{mapplication.id}/verdicts/create", verdict: { type: 'proposer' }
    refute mapplication.verdicts.find_by(account: outsider)
  end

  test 'applications can have proposers only, or proposers and supporters' do
    covers 'gatherings/video-propose@686842', 'gatherings/vote-types@ccfd7a'
    create_gathering(privacy: 'closed', fixed_threshold: 2)
    mapplication = @gathering.mapplications.create!(account: FactoryBot.create(:account, name: 'Applicant Person'), status: 'pending')
    sign_in(@account)

    visit "/g/#{@gathering.slug}/applications"
    assert page.has_content? 'Applicant Person'
    assert page.has_link? 'Propose'
    assert page.has_no_link? 'Support'
    mapplication.verdicts.create!(account: @account, type: 'proposer')
    mapplication.verdicts.create!(account: create_gathering_member, type: 'supporter')
    refute mapplication.meets_threshold

    @gathering.update!(enable_supporters: true)
    sign_in(create_gathering_member)
    visit "/g/#{@gathering.slug}/applications"
    assert page.has_link? 'Support'
    assert mapplication.reload.meets_threshold
  end

  test "an application opened in the modal shows its URL and doesn't focus its discussion form" do
    covers_route 'GET /g/:slug/mapplications/:id'
    create_gathering(privacy: 'closed')
    mapplication = @gathering.mapplications.create!(account: FactoryBot.create(:account), status: 'pending')
    sign_in(@account)
    visit "/g/#{@gathering.slug}/applications"
    find("a[href='/g/#{@gathering.slug}/mapplications/#{mapplication.id}']").click
    within('#modal') { assert page.has_field? 'Subject' }
    # Bootstrap focuses the modal once it's shown, just before shown.bs.modal, which used to move it to Subject
    assert page.has_css?('#modal:focus')
    # The address bar shows the application's own page while it's open, and going back closes it
    assert page.has_current_path?("/g/#{@gathering.slug}/mapplications/#{mapplication.id}")
    page.go_back
    assert page.has_current_path?("/g/#{@gathering.slug}/applications")
    assert page.has_no_css?('#modal.show')
  end

  test 'an application is accepted at the magic number of proposers plus supporters, with at least one proposer' do
    covers 'gatherings/video-magic-number@7fc314', 'gatherings/magic-number@66775d', 'gatherings/median-magic-number@bbe05c'
    create_gathering(privacy: 'closed', fixed_threshold: 2, enable_supporters: true)
    supporters_only = @gathering.mapplications.create!(account: FactoryBot.create(:account), status: 'pending')
    supporters_only.verdicts.create!(account: @account, type: 'supporter')
    supporters_only.verdicts.create!(account: create_gathering_member, type: 'supporter')
    assert_equal 'pending', supporters_only.reload.status

    mapplication = @gathering.mapplications.create!(account: FactoryBot.create(:account), status: 'pending')
    mapplication.verdicts.create!(account: @account, type: 'proposer')
    assert_equal 'pending', mapplication.reload.status
    mapplication.verdicts.create!(account: create_gathering_member, type: 'supporter')
    assert_equal 'accepted', mapplication.reload.status
    assert @gathering.memberships.find_by(account: mapplication.account)
  end

  test 'the magic number can be the median of the numbers members suggest' do
    covers 'gatherings/median-magic-number@bbe05c'
    covers_route 'GET /g/:slug/threshold'
    covers_route 'POST /g/:slug/threshold'
    create_gathering(privacy: 'closed', fixed_threshold: 5, democratic_threshold: true)
    assert_nil @gathering.fixed_threshold
    members = Array.new(2) { FactoryBot.create(:account) }
    members.each { |member| @gathering.memberships.create!(account: member) }

    # Each suggestion moves the median: 4, then of 4 and 1, 3, then of 4, 1 and 2, 2
    [[members[1], 4, 4], [@account, 1, 3], [members[0], 2, 2]].each do |account, number, median|
      sign_in(account)
      visit "/g/#{@gathering.slug}/applications"
      find_field('desired_threshold').fill_in(with: number)
      assert page.has_content? "Automatically accepting applications with #{median}"
    end
    assert_equal 2, @gathering.reload.threshold

    mapplication = @gathering.mapplications.create!(account: FactoryBot.create(:account), status: 'pending')
    mapplication.verdicts.create!(account: @account, type: 'proposer')
    assert_equal 'pending', mapplication.reload.status
    mapplication.verdicts.create!(account: members[0], type: 'proposer')
    assert_equal 'accepted', mapplication.reload.status
  end

  test 'admins add a member by email, making an account for an email that has none' do
    create_gathering
    sign_in(@account)
    visit gathering_path('/members')
    click_link 'Add member'
    fill_in 'Email', with: 'new.member@example.com'
    click_button 'Add member'
    assert page.has_content? 'new.member'
    member = Account.find_by(email: 'new.member@example.com')
    assert @gathering.memberships.find_by(account: member, added_by: @account)
  end
end
