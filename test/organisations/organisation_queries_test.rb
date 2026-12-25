require File.expand_path("#{File.dirname(__FILE__)}/../test_config.rb")

# What organisation and gathering pages read of their records, from the models rather than their templates
class OrganisationQueriesTest < ActiveSupport::TestCase
  test 'affiliates are the organisations that referred its orders' do
    create_event
    affiliate = FactoryBot.create(:organisation)
    account_affiliate = FactoryBot.create(:account)
    @event.orders.create!(account: FactoryBot.create(:account), currency: 'GBP', affiliate_type: 'Organisation', affiliate_id: affiliate.id)
    @event.orders.create!(account: FactoryBot.create(:account), currency: 'GBP', affiliate_type: 'Account', affiliate_id: account_affiliate.id)

    assert_equal [affiliate], @organisation.affiliate_organisations.to_a
  end

  test "the activities and local groups an account admins, and their memberships of the organisation's, by account" do
    create_full_event_hierarchy
    other_activity = FactoryBot.create(:activity, organisation: @organisation)
    elsewhere = FactoryBot.create(:activity, organisation: FactoryBot.create(:organisation))
    admin = FactoryBot.create(:account)
    follower = @organisation.organisationships.create!(account: admin)
    @activity.activityships.create!(account: admin, admin: true)
    other_activityship = other_activity.activityships.create!(account: admin)
    elsewhere.activityships.create!(account: admin, admin: true)
    @local_group.local_groupships.find_or_create_by!(account: admin).set(admin: true)

    assert_equal [@activity], @organisation.activities_admin_by(admin).to_a
    assert_equal [@local_group], @organisation.local_groups_admin_by(admin).to_a
    by_account = @organisation.activityships_by_account(Organisationship.and(id: follower.id))
    assert_equal [admin.id], by_account.keys
    assert_equal [@activity.id, other_activity.id].sort, by_account[admin.id].map(&:activity_id).sort
    assert_includes by_account[admin.id], other_activityship
    assert_equal [@local_group.id], @organisation.local_groupships_by_account(Organisationship.and(id: follower.id))[admin.id].map(&:local_group_id)
  end

  test "its recent message is one to its followers asked to be sent in the last month, not an event's" do
    create_event
    FactoryBot.create(:pmail, organisation: @organisation, mailable: @event).set(requested_send_at: 1.day.ago)
    FactoryBot.create(:pmail, organisation: @organisation).set(requested_send_at: 2.months.ago)
    assert_nil @organisation.recent_pmail

    recent = FactoryBot.create(:pmail, organisation: @organisation).tap { |pmail| pmail.set(requested_send_at: 1.day.ago) }
    assert_equal recent, @organisation.recent_pmail
  end

  test "an account's tickets to an activity are those to its events" do
    create_full_event_hierarchy
    account = FactoryBot.create(:account)
    activity_event = create_event(as: :activity_event, activity: @activity)
    order = activity_event.orders.create!(account: account, currency: 'GBP', value: 0, payment_completed: true)
    ticket = order.tickets.create!(event: activity_event, account: account, ticket_type: activity_event.ticket_types.first, price: 0)
    other = create_event(as: :other)
    other.orders.create!(account: account, currency: 'GBP', value: 0, payment_completed: true)
         .tickets.create!(event: other, account: account, ticket_type: other.ticket_types.first, price: 0)

    assert_equal [ticket], @activity.tickets_of(account).to_a
  end

  test "a gathering's totals are what its members paid and what it spent" do
    create_gathering
    @gathering.memberships.create!(account: FactoryBot.create(:account)).set(paid: 30)
    @gathering.memberships.create!(account: FactoryBot.create(:account)).set(paid: 12)
    team = @gathering.teams.create!(name: 'Kitchen', account: @account)
    @gathering.spends.create!(item: 'Tea', amount: 5, team: team, account: @account, membership: @gathering.memberships.first)
    @gathering.spends.create!(item: 'Cake', amount: 7, team: team, account: @account, membership: @gathering.memberships.first)

    assert_equal 42, @gathering.total_paid
    assert_equal 12, @gathering.total_spent
  end

  test 'carousels shown as buttons or not hidden, and locked activities' do
    create_organisation
    button = FactoryBot.create(:carousel, organisation: @organisation, button: true)
    hidden = FactoryBot.create(:carousel, organisation: @organisation, hidden: true)
    locked = FactoryBot.create(:activity, organisation: @organisation, locked: true)
    open = FactoryBot.create(:activity, organisation: @organisation)

    assert_equal [button], @organisation.carousels.buttons.to_a
    assert_equal [button], @organisation.carousels.visible.to_a
    assert_includes @organisation.carousels.to_a, hidden
    assert_equal [locked], @organisation.activities.locked.to_a
    assert_equal [open], @organisation.activities.unlocked.to_a
  end
end
