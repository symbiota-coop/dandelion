require File.expand_path("#{File.dirname(__FILE__)}/../test_config.rb")

# What event pages read of events and their records, from the models rather than their templates
class EventQueriesTest < ActiveSupport::TestCase
  test "other dates are the organisation's other future public events with the same name and location" do
    create_event(name: 'Circle', location: 'Hall')
    same = create_event(as: :same, name: 'Circle', location: 'Hall')
    create_event(as: :elsewhere, name: 'Circle', location: 'Park')
    create_event(as: :renamed, name: 'Square', location: 'Hall')
    create_event(as: :secret_date, name: 'Circle', location: 'Hall', secret: true)

    assert_equal [same], @event.other_dates.to_a
  end

  test 'future events with the same name leave out this one and past ones' do
    create_event(name: 'Circle')
    other = create_event(as: :other, name: 'Circle')
    create_event(as: :past, name: 'Circle', start_time: 2.months.ago, end_time: 2.months.ago + 1.hour)
    create_event(as: :renamed, name: 'Square')

    assert_equal [other], @event.future_events_with_same_name.to_a
  end

  test 'feedback by account, sent messages newest first, and coordinators' do
    create_event
    giver = FactoryBot.create(:account)
    feedback = @event.event_feedbacks.create!(account: giver, rating: 5)
    @event.event_feedbacks.create!(account: FactoryBot.create(:account))
    older = FactoryBot.create(:pmail, organisation: @organisation, mailable: @event).tap { |pmail| pmail.set(sent_at: 2.days.ago) }
    newer = FactoryBot.create(:pmail, organisation: @organisation, mailable: @event).tap { |pmail| pmail.set(sent_at: 1.day.ago) }
    FactoryBot.create(:pmail, organisation: @organisation, mailable: @event)
    coordinator = FactoryBot.create(:account)
    @event.set(coordinator_id: coordinator.id)
    create_event(as: :uncoordinated)

    assert_equal({ giver.id => feedback }, @event.event_feedbacks_by_account([giver.id]))
    assert_equal [newer, older], @event.sent_pmails.to_a
    assert_equal [coordinator], @organisation.events.coordinators.to_a
  end

  test "tags on future events are those of upcoming public browsable events, A to Z" do
    create_event
    past = create_event(as: :past, start_time: 2.months.ago, end_time: 2.months.ago + 1.hour)
    zebra = FactoryBot.create(:event_tag, name: 'zebra')
    aardvark = FactoryBot.create(:event_tag, name: 'aardvark')
    old = FactoryBot.create(:event_tag, name: 'old')
    [zebra, aardvark].each { |tag| @event.event_tagships.create!(event_tag: tag) }
    past.event_tagships.create!(event_tag: old)

    assert_equal [aardvark, zebra], EventTag.on_future_events.to_a
  end

  test 'ratings: feedback with a rating or answers, and how many gave each rating' do
    create_event
    [5, 5, 3].each { |rating| @event.event_feedbacks.create!(account: FactoryBot.create(:account), rating: rating) }
    answered = @event.event_feedbacks.create!(account: FactoryBot.create(:account), answers: [%w[Q A]])

    assert_equal({ 5 => 2, 3 => 1 }, @event.event_feedbacks.rating_counts)
    assert_equal 3, @event.event_feedbacks.with_rating.count
    assert_equal [answered], @event.event_feedbacks.with_answers.to_a
  end

  test "the home page's feedback is the newest five-star feedback with public answers of each account with an image" do
    create_event
    person = FactoryBot.create(:account).tap { |account| account.set(has_image: true, has_signed_in: true) }
    imageless = FactoryBot.create(:account).tap { |account| account.set(has_signed_in: true) }
    older = @event.event_feedbacks.create!(account: person, rating: 5, answers: [%w[Q Older]])
    older.set(has_public_answers: true, created_at: 2.days.ago)
    newest = create_event(as: :later).event_feedbacks.create!(account: person, rating: 5, answers: [%w[Q Newest]])
    newest.set(has_public_answers: true)
    @event.event_feedbacks.create!(account: imageless, rating: 5, answers: [%w[Q A]]).set(has_public_answers: true)

    feedbacks = EventFeedback.recent_five_star_from_people

    assert_equal [newest.id], feedbacks.map(&:id)
    assert_equal person, feedbacks.first.account
  end

  test 'the filters every model shares' do
    create_event
    account = FactoryBot.create(:account)
    other = create_event(as: :other, name: 'Aardvark')
    gathering = FactoryBot.create(:gathering)
    membership = gathering.memberships.create!(account: account, admin: true)
    gathering.memberships.create!(account: FactoryBot.create(:account))

    assert_equal [other], Event.other_than(@event).to_a
    assert_equal [['Aardvark', other.id], [@event.name, @event.id]], Event.name_options
    assert_includes gathering.memberships.their_accounts.to_a, account
    assert_equal gathering.memberships.count, gathering.memberships.their_accounts.count
    assert_equal [membership], gathering.memberships.as_admin.of_account(account).to_a
    by_id = Event.index_by_id([other.id], only: %i[name])
    assert_equal ['Aardvark'], by_id.values.map(&:name)
    assert_equal [other.id.to_s], by_id.keys
    assert_raises(Mongoid::Errors::AttributeNotLoaded) { by_id.values.first.location }
  end
end
