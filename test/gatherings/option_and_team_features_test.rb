require_relative '../test_config'
require_relative '../helpers/checkout_webhook_helpers'

# A gathering's options and teams, used in the browser as its admin or a member would, and paying for an option. What
# people can't do, and the limits on what fills up, are in rules_test.rb
class GatheringOptionAndTeamFeaturesTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include CheckoutWebhookHelpers

  test 'adding an option, and a member joining and leaving it' do
    create_gathering(privacy: 'open')
    member = create_gathering_member
    sign_in(@account)
    visit gathering_path('/options')
    click_link 'Add an option'
    within('#add-option') do
      fill_in 'Name', with: 'Camping'
      click_button 'Create option'
    end
    assert page.has_content? 'Camping'

    sign_in(member)
    visit gathering_path('/options')
    click_link 'Join'
    assert page.has_link? 'Leave'
    assert @gathering.optionships.find_by(account: member)
    click_link_and_confirm 'Leave'
    assert page.has_link? 'Join'
    assert_nil @gathering.optionships.find_by(account: member)
  end

  test 'creating a team, and a member joining and leaving it' do
    covers_route 'GET /g/:slug/teams/new'
    covers_route 'POST /g/:slug/teams/new'
    covers_route 'POST /g/:slug/teamships/create'
    create_gathering(privacy: 'open')
    member = create_gathering_member
    sign_in(@account)
    visit gathering_path('/teams/new')
    fill_in 'Name', with: 'Kitchen'
    click_button 'Create team'
    assert page.has_content? 'Kitchen'
    team = @gathering.teams.find_by(name: 'Kitchen')

    sign_in(member)
    visit gathering_path("/teams/#{team.id}")
    click_link 'Join'
    assert page.has_link? 'Leave team'
    assert team.teamships.find_by(account: member)
    click_link_and_confirm 'Leave team'
    assert page.has_link? 'Join'
    assert_nil team.teamships.find_by(account: member)
  end

  test "a member turns a team's email notifications back on from their notification settings" do
    covers_route 'GET /accounts/subscriptions'
    covers_route 'GET /g/:slug/teamships/:id/subscribe'
    covers_route 'POST /g/:slug/teamships/:id/set_subscribe'
    create_gathering(privacy: 'open')
    team = @gathering.teams.create!(name: 'Kitchen', account: @account)
    member = create_gathering_member
    teamship = team.teamships.create!(account: member, gathering: @gathering, unsubscribed: true)
    sign_in(member)
    visit '/accounts/subscriptions'
    # Members are also in the gathering's General team
    click_link '2 teams'
    kitchen = find('.subscription-child', text: 'Kitchen')
    kitchen.click_link 'Email notifications off'
    assert kitchen.has_link? 'Email notifications on'
    refute teamship.reload.unsubscribed
  end

  test 'editing and deleting an option' do
    covers_route 'POST /g/:slug/options/:id/destroy'
    create_gathering(privacy: 'open')
    @gathering.options.create!(name: 'Camping', type: 'Tier', account: @account)
    sign_in(@account)
    visit gathering_path('/options')
    click_link 'Camping'
    within('#modal') do
      fill_in 'Name', with: 'Camping field'
      click_button 'Update option'
    end
    assert page.has_link? 'Camping field'

    click_link 'Camping field'
    within('#modal') { click_link_and_confirm 'Delete' }
    assert page.has_link? 'Add an option'
    assert page.has_no_content? 'Camping field'
    assert_equal 0, @gathering.options.count
  end

  test 'editing and deleting a team' do
    covers_route 'GET /g/:slug/teams'
    covers_route 'GET /g/:slug/teams/:id/edit'
    covers_route 'POST /g/:slug/teams/:id/destroy'
    create_gathering(privacy: 'open')
    team = @gathering.teams.create!(name: 'Kitchen', account: @account)
    sign_in(@account)
    visit gathering_path("/teams/#{team.id}")
    click_link 'Edit team'
    fill_in 'Name', with: 'Kitchen crew'
    click_button 'Update team'
    assert page.has_content? 'Kitchen crew'

    click_link 'Edit team'
    click_link_and_confirm 'Delete'
    assert page.has_content? 'General'
    assert page.has_no_content? 'Kitchen crew'
    assert_nil @gathering.teams.find_by(id: team.id)
  end

  test 'choosing an option with a cost, and paying for it by card' do
    create_gathering(privacy: 'open', stripe_pk: 'pk_test_gathering', stripe_sk: 'sk_test_gathering', stripe_endpoint_secret: 'whsec_test')
    @gathering.options.create!(name: 'Camping', type: 'Tier', cost: 20, account: @account)
    member = create_gathering_member
    sign_in(member)
    visit gathering_path('/options')
    click_link 'Join'
    assert page.has_content? 'You owe £20'

    record_stripe_redirect
    Stripe::Checkout::Session.stub(:create, api_object(id: 'cs_gathering', payment_intent: 'pi_gathering')) do
      click_button 'Pay with card'
      assert has_checkout_session?('cs_gathering')
    end
    payment = @gathering.payments.find_by(session_id: 'cs_gathering')
    assert_equal [20, 'GBP'], [payment.amount, payment.currency]
    refute payment.payment_completed

    # Stripe tells the gathering the checkout is paid: a program's request in the member's flow, signed with the
    # gathering's endpoint secret, so the webhook's signature check runs
    deliver_stripe_webhook(gathering_path('/stripe_webhook'), checkout_completed_payload('cs_gathering'), secret: 'whsec_test')
    assert_equal 200, last_response.status # rubocop:disable Dandelion/TestOneParadigm -- Stripe's webhook, a program's request in the member's flow
    assert payment.reload.payment_completed
    assert_equal 20, @gathering.memberships.find_by(account: member).paid

    visit gathering_path('/options')
    assert page.has_content? 'Camping'
    assert page.has_no_content? 'You owe'
  end
end
