require_relative '../test_config'

# What a duplicate of an event copies from it, and what stays behind
class EventDuplicationTest < ActiveSupport::TestCase
  # Values unlike the defaults, for an event whose every copied setting is filled in
  SETTINGS = {
    'time_zone' => 'Europe/Lisbon',
    'email' => 'host@example.com',
    'theme_color' => '#123456',
    'capacity' => 40,
    'suggested_donation' => 12.0,
    'minimum_donation' => 3.0,
    'revenue_share_to_revenue_sharer' => 30,
    'profit_share_to_organiser' => 0, # an event with a revenue sharer has no organiser
    'profit_share_to_coordinator' => 10,
    'redirect_url' => 'https://example.com/redirect',
    'purchase_url' => 'https://example.com/purchase',
    'terms_and_conditions_url' => 'https://example.com/terms',
    'gocardless_instalment_count' => 3,
    'tax_rate_id' => 'txr_123',
    'facebook_pixel_id' => '1234567890',
    'google_ads_conversion_id' => '987654321',
    'google_ads_conversion_label' => 'abc-DEF_1',
    'reminder_hours_before' => 6,
    'feedback_hours_after' => 2
  }.freeze

  # Admin-set billing terms, links to this event elsewhere and what only a site admin sets: none comes with a duplicate
  LEFT_BEHIND = {
    direct_charges: true, donations_to_organisation: true, fixed_contribution_gbp: 5.0, cap_gbp: 100.0, promotion_fee_gbp: 2.0,
    oc_slug: 'an-open-collective-event', facebook_event_url: 'https://facebook.com/events/1', notes: 'Paid the venue',
    stripe_revenue_adjustment: 4.0, featured: true, hidden_from_homepage: true, raw_description: true, hide_deleted_filters: true
  }.freeze

  test 'every event and ticket type field says whether a duplicate copies it' do
    [
      [Event, EventDuplication::DUPLICATED_FIELDS, EventDuplication::NOT_DUPLICATED_FIELDS],
      [TicketType, EventDuplication::TICKET_TYPE_DUPLICATED_FIELDS, EventDuplication::TICKET_TYPE_NOT_DUPLICATED_FIELDS]
    ].each do |model, copied, left|
      assert_empty copied & left, "#{model} fields in both lists"
      assert_empty model.fields.keys - copied - left, "Add these #{model} fields to the list of fields a duplicate copies, or the list it doesn't, in EventDuplication"
      assert_empty (copied + left) - model.fields.keys, "#{model} has no such fields"
    end
  end

  test 'a duplicate copies every setting of the event and its ticket types, and none of its billing terms or links elsewhere' do
    covers 'events/duplicate-copies-settings@94f639'
    create_full_event_hierarchy(event_options: { prices: [10] })
    revenue_sharer = FactoryBot.create(:account)
    revenue_sharer.organisationships.create!(organisation: @organisation, stripe_connect_json: { 'stripe_user_id' => 'acct_sharer' }.to_json)
    @event.set(settings.merge(LEFT_BEHIND).merge(
                 'coordinator_id' => FactoryBot.create(:account).id,
                 'revenue_sharer_id' => revenue_sharer.id
               ))
    feedback_activity = FactoryBot.create(:activity, organisation: @organisation)
    @event.set(feedback_activity_id: feedback_activity.id)
    @event.ticket_types.first.set(description: 'Includes lunch', quantity: 7, slots: 2, hidden: true, order: 3,
                                  max_quantity_per_transaction: 2, range_min: 5.0, range_max: 50.0, minimum_monthly_donation: 1.0)
    @event.reload
    assert_empty EventDuplication::DUPLICATED_FIELDS.select { |field| @event.attributes[field].nil? }, 'Every copied field has a value to copy'
    # Evergreen events have no times: duplicating one is in evergreen_test.rb
    assert_empty (EventDuplication::DUPLICATED_FIELDS - %w[evergreen]).select { |field| @event.attributes[field] == false }, 'Every copied boolean is true, unlike its default'

    duplicate = @event.duplicate!(@account)

    EventDuplication::DUPLICATED_FIELDS.each do |field|
      assert_equal @event.attributes[field], duplicate.attributes[field], field
    end
    original_type = @event.ticket_types.first
    duplicate_type = duplicate.ticket_types.first
    EventDuplication::TICKET_TYPE_DUPLICATED_FIELDS.each do |field|
      assert_equal original_type.attributes[field], duplicate_type.attributes[field], "ticket type #{field}"
    end
    LEFT_BEHIND.each do |field, value|
      assert_equal value, @event.send(field), "the original's #{field}"
      refute_equal value, duplicate.send(field), field
    end
    assert_equal feedback_activity, @event.feedback_activity
    assert_nil duplicate.feedback_activity
    refute_equal @event.slug, duplicate.slug
  end

  test 'a duplicate keeps the coordinates and time zone of its location, without looking either up again' do
    create_full_event_hierarchy
    @event.update!(location: 'Lisbon, Portugal')
    @event.set(coordinates: [-9.1393, 38.7223], time_zone: 'Europe/Lisbon')
    @event.reload

    lookups = []
    geocode = lambda { |query, *|
      lookups << [:geocode, query]
      []
    }
    look_up_zone = lambda { |*coordinates|
      lookups << [:time_zone, coordinates]
      raise Timezone::Error::Google, 'refused'
    }
    duplicate = Geocoder.stub(:search, geocode) do
      Timezone.stub(:lookup, look_up_zone) { @event.duplicate!(@account) }
    end

    assert_empty lookups
    assert_equal 'Lisbon, Portugal', duplicate.location
    assert_equal [-9.1393, 38.7223], duplicate.reload.coordinates
    assert_equal 'Europe/Lisbon', duplicate.time_zone
  end

  # A value unlike the default for each copied setting with none above: true for a boolean, text for a string, so every
  # copied field is checked. The ids are set in the test, and evergreen events have no times
  def settings
    EventDuplication::DUPLICATED_FIELDS.to_h do |field|
      next [field, SETTINGS[field]] if SETTINGS.key?(field)
      next [field, true] if Event.fields[field].type == Mongoid::Boolean
      next [field, @event.attributes[field]] unless @event.attributes[field].nil?

      [field, "#{field.humanize} text"]
    end.except('evergreen', 'coordinator_id', 'revenue_sharer_id')
  end
end
