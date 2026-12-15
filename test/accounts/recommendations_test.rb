require_relative '../test_config'

# The nightly recommendations (Event.recommend), for accounts active in the last year: people someone went to events
# with, and the events they're going to
class AccountRecommendationsTest < ActiveSupport::TestCase
  test 'running the recommendations again skips accounts recommended to recently, so an interrupted run can finish' do
    create_event(name: 'Breathwork Circle', start_time: 2.weeks.ago, end_time: 2.weeks.ago + 2.hours, prices: [0])
    create_event(name: 'Sound Bath', prices: [0], as: :sound_bath)
    alice = FactoryBot.create(:account, name: 'Alice Attendee', has_signed_in: true, last_active: Time.now)
    bob = FactoryBot.create(:account, name: 'Bob Attendee', has_signed_in: true, last_active: Time.now)
    [alice, bob].each { |account| @event.tickets.create!(account: account, ticket_type: @event.ticket_types.first, payment_completed: true) }

    capture_io { Event.recommend }
    [alice, bob].each { |account| assert_in_delta Time.now, account.reload.account_recommendation_cache.recommended_at, 60 }

    # Bob is going to the sound bath now. The run that recommended to Bob was interrupted before Alice, whose
    # recommendations are from yesterday
    @sound_bath.tickets.create!(account: bob, ticket_type: @sound_bath.ticket_types.first, payment_completed: true)
    alice.account_recommendation_cache.set(recommended_at: 1.day.ago)
    bob_recommended_at = bob.account_recommendation_cache.recommended_at
    assert_empty alice.recommended_events

    capture_io { Event.recommend }

    assert_equal [@sound_bath.id.to_s], alice.reload.recommended_events.map(&:first)
    assert_in_delta Time.now, alice.account_recommendation_cache.recommended_at, 60
    assert_equal bob_recommended_at, bob.reload.account_recommendation_cache.recommended_at
  end
end
