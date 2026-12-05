require_relative '../test_config'

# What an organisation's events listing offers to filter by (OrganisationListingFilters): the tags and local groups of
# its live public upcoming events, kept for a few minutes as they're the same whatever the filters
class EventListingFiltersTest < ActiveSupport::TestCase
  include Capybara::DSL

  def tag(event, name)
    event.event_tagships.create!(event_tag: EventTag.find_by(name:) || FactoryBot.create(:event_tag, name:))
  end

  def past
    { start_time: 10.days.ago, end_time: 10.days.ago + 2.hours }
  end

  test 'the listing offers the tags of its live public upcoming events, its own and those it cohosts' do
    create_event
    tag(@event, 'dance')
    tag(@event, 'breathwork')
    other_organisation = FactoryBot.create(:organisation)
    cohosted_event = FactoryBot.create(:event, organisation: other_organisation)
    cohosted_event.cohostships.create!(organisation: @organisation)
    tag(cohosted_event, 'sound')
    tag(FactoryBot.create(:event, organisation: other_organisation), 'elsewhere')
    tag(create_event(as: :past_event, **past), 'bygone')
    tag(create_event(as: :secret_event, secret: true), 'hush')
    tag(create_event(as: :locked_event, locked: true), 'bolted')
    tag(create_event(as: :deleted_event), 'binned')
    @deleted_event.destroy

    assert_equal %w[breathwork dance sound].map { |name| [name, EventTag.find_by(name:).id.to_s] }, @organisation.listing_event_tag_options
  end

  test 'the listing offers the local groups of its live public upcoming events' do
    create_organisation
    stockholm = FactoryBot.create(:local_group, organisation: @organisation, name: 'Stockholm')
    malmo = FactoryBot.create(:local_group, organisation: @organisation, name: 'Malmö')
    FactoryBot.create(:local_group, organisation: @organisation, name: 'Uppsala')
    create_event(as: :upcoming_event, local_group: stockholm)
    create_event(as: :past_event, local_group: malmo, **past)

    assert_equal ['Stockholm'], @organisation.listing_local_group_names
  end

  test 'the options are kept for a few minutes, so listings in that time ask the database nothing for them' do
    create_event
    tag(@event, 'dance')
    assert_equal ['dance'], @organisation.listing_event_tag_options.map(&:first)

    organisation = Organisation.find(@organisation.id)
    commands = mongo_commands_during { assert_equal ['dance'], organisation.listing_event_tag_options.map(&:first) }
    assert_empty commands

    tag(@event, 'sound')
    assert_equal ['dance'], @organisation.listing_event_tag_options.map(&:first)
    travel Organisation::LISTING_FILTERS_TTL + 1.second
    assert_equal %w[dance sound], @organisation.listing_event_tag_options.map(&:first)
  end

  test 'a visitor can filter the listing by the tags and local groups it offers' do
    create_event(name: 'Tagged breath event')
    tag(@event, 'breathwork')
    create_event(as: :dance_event, name: 'Tagged dance event', local_group: FactoryBot.create(:local_group, organisation: @organisation, name: 'Stockholm'))
    tag(@dance_event, 'dance')

    visit "/o/#{@organisation.slug}/events?search=1"
    assert page.has_select?('event_tag_id', with_options: %w[breathwork dance])
    assert page.has_content?('Tagged breath event')
    select 'dance', from: 'event_tag_id'
    assert page.has_content?('Tagged dance event')
    assert page.has_no_content?('Tagged breath event')

    FactoryBot.create(:carousel, organisation: @organisation, button: true)
    visit "/o/#{@organisation.slug}/events"
    assert page.has_select?('near', with_options: [@organisation.near_select_option('Stockholm')])
  end
end
