require_relative '../test_config'
require_relative '../helpers/gatherings_helpers'

# Members' teams, options, tiers, shifts, items and spends: who can add and change them, and that each route finds only
# its own gathering's
class GatheringMemberRecordsTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include GatheringsHelpers

  test 'team edit rejects gathering_id from params' do
    covers_route 'POST /g/:slug/teams/:id/edit'
    create_two_gatherings
    team = @gathering.teams.find_by(name: 'General')

    sign_in_with_rack(@account)
    post "/g/#{@gathering.slug}/teams/#{team.id}/edit", team: { name: team.name, gathering_id: @other_gathering.id }

    assert last_response.redirect?
    assert_equal "/g/#{@gathering.slug}/teams/#{team.id}", URI(last_response.location).path
    assert_equal @gathering.id, team.reload.gathering_id
  end

  test 'a gathering admin adds a member to one of its teams' do
    covers_route 'POST /g/:slug/teamships/new'
    create_gathering
    member = create_gathering_member
    team = @gathering.teams.create!(name: 'Kitchen', account: @account)

    sign_in_with_rack(@account)
    post "/g/#{@gathering.slug}/teamships/new", teamship: { account_id: member.id, team_id: team.id }

    assert last_response.redirect?
    assert_equal "/g/#{@gathering.slug}/teams", URI(last_response.location).path
    teamship = team.teamships.find_by(account: member)
    assert teamship
    assert_equal @gathering.id, teamship.gathering_id
  end

  test 'teamship create cannot attach a team from another gathering' do
    create_two_gatherings
    other_team = @other_gathering.teams.create!(name: 'Kitchen', account: @other_account)

    sign_in_with_rack(@account)
    post "/g/#{@gathering.slug}/teamships/new", teamship: { account_id: @account.id, team_id: other_team.id }

    assert last_response.ok?
    assert_includes last_response.body, 'Some errors prevented the teamship from being saved'
    refute other_team.teamships.find_by(account: @account)
  end

  test 'a gathering admin adds a member to one of its options' do
    covers_route 'POST /g/:slug/optionships/new'
    create_gathering
    member = create_gathering_member
    option = @gathering.options.create!(name: 'Cabin', type: 'Accommodation', account: @account)

    sign_in_with_rack(@account)
    post "/g/#{@gathering.slug}/optionships/new", optionship: { account_id: member.id, option_id: option.id }

    assert last_response.redirect?
    assert_equal "/g/#{@gathering.slug}/options", URI(last_response.location).path
    optionship = option.optionships.find_by(account: member)
    assert optionship
    assert_equal @gathering.id, optionship.gathering_id
  end

  test 'optionship create cannot attach an option from another gathering' do
    create_two_gatherings
    other_option = @other_gathering.options.create!(name: 'Cabin', type: 'Accommodation', account: @other_account)

    sign_in_with_rack(@account)
    post "/g/#{@gathering.slug}/optionships/new", optionship: { account_id: @account.id, option_id: other_option.id }

    assert last_response.ok?
    assert_includes last_response.body, 'Some errors prevented the optionship from being saved'
    refute other_option.optionships.find_by(account: @account)
  end

  test 'members can join open options but are not offered those by invitation' do
    create_gathering
    member = create_gathering_member
    open_option = @gathering.options.create!(name: 'Tent', type: 'Accommodation', account: @account)
    @gathering.options.create!(name: 'Cabin', type: 'Accommodation', account: @account, by_invitation: true)

    sign_in(member)
    visit "/g/#{@gathering.slug}/options"
    within(find('tr', text: 'Cabin')) do
      assert page.has_content? 'By invitation'
      assert page.has_no_link? 'Join'
    end
    within(find('tr', text: 'Tent')) { click_link 'Join' }
    assert page.has_link? 'Leave'
    assert open_option.optionships.find_by(account: member)
  end

  test 'members cannot join an option by invitation through its route' do
    create_gathering
    member = create_gathering_member
    invitation_option = @gathering.options.create!(name: 'Cabin', type: 'Accommodation', account: @account, by_invitation: true)

    sign_in_with_rack(member)
    post "/g/#{@gathering.slug}/optionships/create", option_id: invitation_option.id
    assert_equal 403, last_response.status
    refute invitation_option.optionships.find_by(account: member)
  end

  test 'shift create cannot use a role from another rota' do
    covers_route 'POST /g/:slug/rotas/:id/create_shift'
    create_two_gatherings
    rota = @gathering.rotas.create!(name: 'Kitchen', account: @account)
    rslot = Rslot.create!(name: 'Morning', rota: rota)
    other_rota = @other_gathering.rotas.create!(name: 'Bar', account: @other_account)
    other_role = Role.create!(name: 'Barista', rota: other_rota)

    sign_in_with_rack(@account)
    post "/g/#{@gathering.slug}/rotas/#{rota.id}/create_shift", shift: { account_id: @account.id, role_id: other_role.id, rslot_id: rslot.id }

    assert_equal 404, last_response.status
    refute Shift.find_by(role: other_role)
    refute Shift.find_by(rslot: rslot)
  end

  test 'self-service shift create scopes roles and slots to its rota' do
    covers_route 'POST /g/:slug/shifts/create'
    create_two_gatherings
    rota = @gathering.rotas.create!(name: 'Kitchen', account: @account)
    rslot = Rslot.create!(name: 'Morning', rota: rota)
    other_rota = @other_gathering.rotas.create!(name: 'Bar', account: @other_account)
    other_role = Role.create!(name: 'Barista', rota: other_rota)

    sign_in_with_rack(@account)
    post "/g/#{@gathering.slug}/shifts/create", rota_id: rota.id, role_id: other_role.id, rslot_id: rslot.id

    assert_equal 404, last_response.status
    refute Shift.find_by(role: other_role)
    refute Shift.find_by(rslot: rslot)
  end

  test "a gathering's rota routes only find its own rotas, roles, slots and shifts" do
    covers_route 'GET /g/:slug/roles/:id/edit'
    covers_route 'GET /g/:slug/shifts/:id/edit'
    covers_route 'POST /g/:slug/roles/create'
    covers_route 'POST /g/:slug/rslots/:id/destroy'
    create_two_gatherings
    rota = @gathering.rotas.create!(name: 'Kitchen', account: @account)
    other_rota = @other_gathering.rotas.create!(name: 'Bar', account: @other_account)
    other_role = Role.create!(name: 'Barista', rota: other_rota)
    other_rslot = Rslot.create!(name: 'Evening', rota: other_rota)
    barista = FactoryBot.create(:account, name: 'Secret Barista')
    @other_gathering.memberships.create!(account: barista)
    other_shift = Shift.create!(account: barista, role: other_role, rslot: other_rslot, rota: other_rota)

    # An admin of one gathering, asking through it for another gathering's records
    sign_in_with_rack(@account)
    get "/g/#{@gathering.slug}/shifts/#{other_shift.id}/edit"
    assert_equal 404, last_response.status
    refute_includes last_response.body, 'Secret Barista'
    get "/g/#{@gathering.slug}/roles/#{other_role.id}/edit"
    assert_equal 404, last_response.status
    post "/g/#{@gathering.slug}/rslots/#{other_rslot.id}/destroy"
    assert_equal 404, last_response.status
    assert Rslot.find(other_rslot.id)
    post "/g/#{@gathering.slug}/roles/create", rota_id: other_rota.id, name: 'Intruder'
    assert_equal 404, last_response.status
    refute other_rota.roles.find_by(name: 'Intruder')
    # and through its own rota, its own
    post "/g/#{@gathering.slug}/roles/create", rota_id: rota.id, name: 'Cook'
    assert rota.roles.find_by(name: 'Cook')
  end

  test 'member cannot reassign their shift to another account' do
    covers_route 'POST /g/:slug/shifts/:id/edit'
    create_gathering
    member = FactoryBot.create(:account)
    other_member = FactoryBot.create(:account)
    @gathering.memberships.create!(account: member)
    @gathering.memberships.create!(account: other_member)
    rota = @gathering.rotas.create!(name: 'Kitchen', account: @account)
    role = Role.create!(name: 'Cook', rota: rota)
    rslot = Rslot.create!(name: 'Morning', rota: rota)
    shift = Shift.create!(account: member, role: role, rslot: rslot, rota: rota)

    sign_in_with_rack(member)
    post "/g/#{@gathering.slug}/shifts/#{shift.id}/edit", shift: { account_id: other_member.id }

    assert_equal member.id, shift.reload.account_id
    assert_equal member.id, shift.membership.account_id
  end

  test 'members cannot create paid options or make free options paid' do
    covers_route 'POST /g/:slug/options/:id/edit'
    covers_route 'POST /g/:slug/options/new'
    create_gathering
    member = FactoryBot.create(:account)
    @gathering.memberships.create!(account: member)
    free_option = @gathering.options.create!(name: 'Tent', type: 'Accommodation', account: member)

    sign_in_with_rack(member)
    post "/g/#{@gathering.slug}/options/new", option: { name: 'Cabin', type: 'Accommodation', cost: 100 }
    post "/g/#{@gathering.slug}/options/#{free_option.id}/edit", option: { name: 'Tent', cost: 100 }

    assert_equal 0, @gathering.options.find_by(name: 'Cabin').cost
    assert_equal 0, free_option.reload.cost
  end

  test 'admins can create paid options, and members are not offered a cost' do
    covers_route 'GET /g/:slug/options'
    create_gathering
    member = create_gathering_member

    sign_in(@account)
    visit "/g/#{@gathering.slug}/options"
    click_link 'Add an option'
    within('#add-option') do
      fill_in 'Name', with: 'Cabin'
      fill_in 'Cost', with: '100'
      click_button 'Create option'
    end
    assert page.has_content? 'Cabin'
    assert_equal 100, @gathering.options.find_by(name: 'Cabin').cost

    sign_in(member)
    visit "/g/#{@gathering.slug}/options"
    click_link 'Add an option'
    within('#add-option') do
      assert page.has_content? 'Only admins can add paid options'
      assert page.has_field? 'Cost', disabled: true
    end
  end

  test 'admins edit an option in a modal from the options page' do
    create_gathering
    option = @gathering.options.create!(name: 'Tent', type: 'Accommodation', account: @account)
    sign_in(@account)

    visit "/g/#{@gathering.slug}/options"
    click_link 'Tent'
    within '#modal' do
      assert page.has_field? 'Name', with: 'Tent'
      fill_in 'Name', with: 'Bell tent'
      click_button 'Update option'
    end
    assert page.has_content? 'Bell tent'
    assert page.has_current_path?("/g/#{@gathering.slug}/options", ignore_query: true)
    assert_equal 'Bell tent', option.reload.name
  end

  test 'inventory item cannot be assigned a team from another gathering' do
    create_two_gatherings
    other_team = @other_gathering.teams.create!(name: 'Kitchen', account: @other_account)
    item = @gathering.inventory_items.build(name: 'Tent', team: other_team, account: @account)
    refute item.valid?
    assert_includes item.errors[:team], 'must belong to the same gathering'
  end

  test 'spend cannot be assigned a team from another gathering' do
    create_two_gatherings
    other_team = @other_gathering.teams.create!(name: 'Kitchen', account: @other_account)
    spend = @gathering.spends.build(item: 'Food', amount: 10, team: other_team, account: @account)
    refute spend.valid?
    assert_includes spend.errors[:team], 'must belong to the same gathering'
  end

  test 'admin reassigning a spend updates its membership' do
    create_gathering
    member = FactoryBot.create(:account, name: 'Member Person')
    member_membership = @gathering.memberships.create!(account: member)
    team = @gathering.teams.find_by(name: 'General')
    spend = @gathering.spends.create!(item: 'Food', amount: 10, team: team, account: @account)

    sign_in(@account)
    visit "/g/#{@gathering.slug}/budget"
    click_link 'Food'
    select 'Member Person', from: 'Paid by'
    click_button 'Update spend'
    # Back on the budget, which shows who spent it
    assert page.has_link? 'Member Person'

    spend.reload
    assert_equal member.id, spend.account_id
    assert_equal member_membership.id, spend.membership_id
  end

  test 'joining a tier requests its cost, until the tier is full' do
    covers 'gatherings/video-join-tier-payment@1d3412'
    create_gathering
    member = FactoryBot.create(:account)
    @gathering.memberships.create!(account: member)
    @gathering.options.create!(name: 'Standard', type: 'Tier', capacity: 1, cost: 100, account: @account)

    sign_in(member)
    visit "/g/#{@gathering.slug}/options"
    click_link 'Join'
    assert page.has_content? 'You owe £100'
    assert_equal 100, @gathering.memberships.find_by(account: member).requested_contribution
    assert @gathering.memberships.find_by(account: member).owes_contribution?

    sign_in(@account)
    visit "/g/#{@gathering.slug}/options"
    within(find('tr', text: 'Standard')) do
      assert page.has_content? 'Full'
      assert page.has_no_link? 'Join'
    end
  end

  test 'leaving a tier stops requesting its cost' do
    create_gathering
    member = FactoryBot.create(:account)
    @gathering.memberships.create!(account: member)
    @gathering.options.create!(name: 'Standard', type: 'Tier', cost: 100, account: @account)

    sign_in(member)
    visit "/g/#{@gathering.slug}/options"
    click_link 'Join'
    assert page.has_content? 'You owe £100'
    click_link_and_confirm 'Leave'
    assert page.has_link? 'Join'
    assert page.has_no_content? 'You owe'
    assert_equal 0, @gathering.memberships.find_by(account: member).requested_contribution
  end

  test 'a full tier takes no one else through its route' do
    covers_route 'POST /g/:slug/optionships/create'
    create_gathering
    tier = @gathering.options.create!(name: 'Standard', type: 'Tier', capacity: 1, cost: 100, account: @account)
    tier.optionships.create!(account: create_gathering_member, gathering: @gathering)

    sign_in_with_rack(@account)
    post "/g/#{@gathering.slug}/optionships/create", option_id: tier.id
    refute tier.optionships.find_by(account: @account)
  end

  test "members can't change or remove another member's shift, teamship or optionship, nor can anyone signed out" do
    covers_route 'POST /g/:slug/optionships/:id/destroy'
    covers_route 'POST /g/:slug/shifts/:id/destroy'
    covers_route 'POST /g/:slug/teamships/:id/destroy'
    create_gathering
    member = create_gathering_member
    other = create_gathering_member(name: 'Other Person')
    rota = @gathering.rotas.create!(name: 'Kitchen', account: @account)
    shift = Shift.create!(account: other, role: Role.create!(name: 'Cook', rota: rota), rslot: Rslot.create!(name: 'Morning', rota: rota), rota: rota)
    team = @gathering.teams.create!(name: 'Garden', account: @account)
    teamship = team.teamships.create!(account: other, gathering: @gathering)
    optionship = Optionship.create!(account: other, option: @gathering.options.create!(name: 'Tent', type: 'Accommodation', account: @account), gathering: @gathering)

    sign_in_with_rack(member)
    post "/g/#{@gathering.slug}/shifts/#{shift.id}/destroy"
    assert_equal 403, last_response.status
    post "/g/#{@gathering.slug}/teamships/#{teamship.id}/destroy"
    assert_equal 403, last_response.status
    post "/g/#{@gathering.slug}/optionships/#{optionship.id}/destroy"
    assert_equal 403, last_response.status
    assert [Shift.find(shift.id), Teamship.find(teamship.id), Optionship.find(optionship.id)].all?

    clear_cookies
    post "/g/#{@gathering.slug}/optionships/#{optionship.id}/destroy"
    assert_equal 403, last_response.status
    assert Optionship.find(optionship.id)
  end

  test "unsubscribing a teamship from a team's emails clears its member's subscriptions to the team's posts, not the admin's" do
    covers_route 'POST /g/:slug/teamships/:id/unsubscribe'
    create_gathering
    member = create_gathering_member
    team = @gathering.teams.create!(name: 'Garden', account: @account)
    team.teamships.create!(account: @account, gathering: @gathering)
    teamship = team.teamships.create!(account: member, gathering: @gathering)
    team_post = team.posts.create!(subject: 'Planting', account: @account)
    [@account, member].each { |account| team_post.subscriptions.find_or_create_by!(account: account) }

    sign_in_with_rack(@account)
    post "/g/#{@gathering.slug}/teamships/#{teamship.id}/unsubscribe"
    assert teamship.reload.unsubscribed
    refute team_post.subscriptions.find_by(account: member)
    assert team_post.subscriptions.find_by(account: @account)
  end
end
