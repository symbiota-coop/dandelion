require_relative '../test_config'

class TicketTypesTest < ActiveSupport::TestCase
  include Rack::Test::Methods

  test 'creating a ticket type generates a secret token' do
    create_event(prices: [0])
    ticket_type = @event.ticket_types.first

    assert_equal ticket_type.token, ticket_type.public_id
    assert_match(/\A\h{8}-\h{4}-4\h{3}-[89ab]\h{3}-\h{12}\z/, ticket_type.token)
  end

  test 'saving a legacy ticket type does not backfill a token' do
    create_event(prices: [0])
    ticket_type = @event.ticket_types.first
    ticket_type.unset(:token)
    ticket_type.reload
    ticket_type.update_attributes!(name: 'Renamed')

    assert_nil ticket_type.reload.token
    assert_equal ticket_type.id.to_s, ticket_type.public_id
  end

  test 'secret ticket types are revealed by token, or by mongo id only if legacy' do
    create_event(prices: [0])
    ticket_type = @event.ticket_types.create!(name: 'Secret squirrel', price: 0, quantity: 10, hidden: true)

    get "/e/#{@event.slug}"
    refute_includes last_response.body, 'Secret squirrel'

    get "/e/#{@event.slug}?ticket_type_id=#{ticket_type.id}"
    refute_includes last_response.body, 'Secret squirrel'

    get "/e/#{@event.slug}?ticket_type_id=#{ticket_type.token}"
    assert_includes last_response.body, 'Secret squirrel'

    ticket_type.unset(:token)
    get "/e/#{@event.slug}?ticket_type_id=#{ticket_type.id}"
    assert_includes last_response.body, 'Secret squirrel'
  end

  test 'nested ticket type and ticket group attributes cannot take over another event\'s tickets or ticket types' do
    covers_route 'POST /e/:slug/edit'
    create_event(prices: [0])
    ticket_type = @event.ticket_types.first
    ticket_group = @event.ticket_groups.create!(name: 'Group', capacity: 10)
    other_event = FactoryBot.create(:event, prices: [0])
    other_ticket_type = other_event.ticket_types.first
    other_ticket = other_event.tickets.create!(account: FactoryBot.create(:account), ticket_type: other_ticket_type, payment_completed: true)

    sign_in_with_rack(@account)
    post "/e/#{@event.slug}/edit", event: {
      ticket_types_attributes: { '0' => { id: ticket_type.id, name: 'Renamed', ticket_group_id: ticket_group.id, ticket_ids: [other_ticket.id] } },
      ticket_groups_attributes: { '0' => { id: ticket_group.id, name: 'Group', ticket_type_ids: [other_ticket_type.id] } }
    }

    assert last_response.redirect?
    ticket_type.reload
    assert_equal 'Renamed', ticket_type.name
    assert_equal ticket_group.id, ticket_type.ticket_group_id
    assert_equal other_ticket_type.id, other_ticket.reload.ticket_type_id
    assert_nil other_ticket_type.reload.ticket_group_id
  end

  test 'a ticket cannot take a ticket type from another event' do
    covers_route 'POST /e/:slug/create_ticket'
    create_event(prices: [0])
    other_event = FactoryBot.create(:event, prices: [0])
    other_ticket_type = other_event.ticket_types.first

    ticket = @event.tickets.build(account: FactoryBot.create(:account), ticket_type: other_ticket_type, complimentary: true)
    refute ticket.valid?
    assert_includes ticket.errors[:ticket_type], 'must belong to the same event'

    sign_in_with_rack(@account)
    post "/e/#{@event.slug}/create_ticket", ticket: { name: 'Guest', email: 'guest@example.com', ticket_type_id: other_ticket_type.id.to_s, price: '0' }

    assert last_response.redirect?
    assert_equal 0, other_ticket_type.tickets.count
    assert_equal 0, @event.tickets.count
  end

  test 'parses fixed price from price_or_range' do
    event = FactoryBot.build(:event)
    ticket_type = TicketType.new(event: event, price_or_range: '25', price_or_range_submitted: true, name: 'Standard', quantity: 10)

    assert ticket_type.valid?, ticket_type.errors.full_messages.join(', ')
    assert_equal 25.0, ticket_type.price
    assert_nil ticket_type.range_min
    assert_nil ticket_type.range_max
  end

  test 'parses price range from price_or_range' do
    event = FactoryBot.build(:event)
    ticket_type = TicketType.new(event: event, price_or_range: '10-100', price_or_range_submitted: true, name: 'Sliding scale', quantity: 10)

    assert ticket_type.valid?, ticket_type.errors.full_messages.join(', ')
    assert_nil ticket_type.price
    assert_equal 10.0, ticket_type.range_min
    assert_equal 100.0, ticket_type.range_max
    assert_equal '10-100', ticket_type.price_or_range
  end

  test 'updates existing ticket type via nested attributes' do
    create_event(prices: [0])
    ticket_type = @event.ticket_types.first

    assert @event.update_attributes(ticket_types_attributes: {
                                      '0' => {
                                        'id' => ticket_type.id.to_s,
                                        'name' => 'Updated pass',
                                        'quantity' => 5,
                                        'price' => 0
                                      }
                                    })

    ticket_type.reload
    assert_equal 'Updated pass', ticket_type.name
    assert_equal 5, ticket_type.quantity
  end

  test 'refreshing after nested ticket type saves loads the event once per refresh and skips unchanged writes' do
    create_event(prices: [0, 0, 0])
    event = Event.find(@event.id)
    attributes = event.ticket_types.each_with_index.to_h do |ticket_type, i|
      [i.to_s, { 'id' => ticket_type.id.to_s, 'name' => "Pass #{i}" }]
    end
    refreshes = 0
    event.define_singleton_method(:refresh_sold_out_cache_and_notify_waitlist) do
      refreshes += 1
      super()
    end
    commands = mongo_commands_during { assert event.update_attributes(ticket_types_attributes: attributes) }

    event_reads = commands.count { |c| c['find'] == 'events' }
    sold_out_cache_writes = commands.count { |c| c['update'] == 'ticket_types' && c['updates'].first['u'].fetch('$set', {}).key?('sold_out_cache') }
    assert_equal 3, refreshes
    assert_operator event_reads, :<=, refreshes
    assert_equal 0, sold_out_cache_writes
  end

  test 'saving unchanged ticket types via nested attributes does not refresh the event' do
    create_event(prices: [0, 0])
    event = Event.find(@event.id)
    changed_type, unchanged_type = event.ticket_types.to_a
    refreshes = 0
    event.define_singleton_method(:refresh_sold_out_cache_and_notify_waitlist) do
      refreshes += 1
      super()
    end

    assert event.update_attributes(ticket_types_attributes: {
                                     '0' => { 'id' => changed_type.id.to_s, 'name' => 'Renamed' },
                                     '1' => { 'id' => unchanged_type.id.to_s, 'name' => unchanged_type.name }
                                   })

    assert_equal 1, refreshes
  end

  test 'ticket type sold-out caches ignore unsaved event edits when the event is invalid' do
    create_event(prices: [0], capacity: 10)
    ticket_type = @event.ticket_types.first
    ticket_type.set(quantity: 5)

    event = Event.find(@event.id)
    refute event.update_attributes(name: nil, capacity: 0, ticket_types_attributes: {
                                     '0' => { 'id' => ticket_type.id.to_s, 'name' => 'Renamed' }
                                   })

    assert_equal 'Renamed', ticket_type.reload.name
    refute ticket_type.sold_out_cache
  end

  test 'nested ticket type changes still refresh sold-out caches when the event is invalid' do
    create_event(prices: [0])
    ticket_type = @event.ticket_types.first
    ticket_type.set(quantity: 1)
    ticket_type.tickets.create!(event: @event, payment_completed: true)
    assert ticket_type.reload.sold_out_cache

    event = Event.find(@event.id)
    refute event.update_attributes(name: nil, ticket_types_attributes: {
                                     '0' => { 'id' => ticket_type.id.to_s, 'quantity' => 2 }
                                   })

    refute ticket_type.reload.sold_out_cache
  end

  test 'changing event capacity refreshes sold-out caches' do
    create_event(prices: [0])
    ticket_type = @event.ticket_types.first
    ticket_type.tickets.create!(event: @event, payment_completed: true)
    refute @event.reload.sold_out_cache

    assert @event.update_attributes(capacity: 1)

    assert @event.reload.sold_out_cache
    assert ticket_type.reload.sold_out_cache
  end

  test 'changing ticket group capacity refreshes sold-out caches' do
    create_event(prices: [0])
    ticket_group = @event.ticket_groups.create!(name: 'Group', capacity: 5)
    ticket_type = @event.ticket_types.first
    ticket_type.update_attributes!(ticket_group: ticket_group)
    ticket_type.tickets.create!(event: @event, payment_completed: true)
    refute ticket_type.reload.sold_out_cache

    ticket_group.update_attributes!(capacity: 1)

    assert ticket_type.reload.sold_out_cache
    assert @event.reload.sold_out_cache
  end

  test 'saving unchanged ticket groups via nested attributes does not refresh the event' do
    create_event(prices: [0])
    changed_group = @event.ticket_groups.create!(name: 'Changed', capacity: 5)
    unchanged_group = @event.ticket_groups.create!(name: 'Unchanged', capacity: 5)
    event = Event.find(@event.id)
    refreshes = 0
    event.define_singleton_method(:refresh_sold_out_cache_and_notify_waitlist) do
      refreshes += 1
      super()
    end

    assert event.update_attributes(ticket_groups_attributes: {
                                     '0' => { 'id' => changed_group.id.to_s, 'name' => 'Renamed' },
                                     '1' => { 'id' => unchanged_group.id.to_s, 'name' => unchanged_group.name }
                                   })

    assert_equal 1, refreshes
  end

  test 'destroys existing ticket type via nested attributes' do
    create_event(prices: [0])
    ticket_type = @event.ticket_types.first

    assert @event.update_attributes(ticket_types_attributes: {
                                      '0' => { 'id' => ticket_type.id.to_s, '_destroy' => '1' }
                                    })

    refute TicketType.and(id: ticket_type.id).exists?
  end

  test 'ignores nested attributes for missing ticket type id' do
    create_event(prices: [0])
    original_count = @event.ticket_types.count
    stale_id = BSON::ObjectId.new

    assert @event.update_attributes(ticket_types_attributes: {
                                      '0' => {
                                        'id' => stale_id.to_s,
                                        'name' => 'Ghost pass',
                                        'quantity' => 1,
                                        'price' => 0
                                      }
                                    })

    assert_equal original_count, @event.reload.ticket_types.count
    refute @event.ticket_types.and(id: stale_id).exists?
  end

  test 'rejects nested destroy when id is not on event regardless of _destroy flag' do
    create_event(as: :event1, prices: [0])
    create_event(as: :event2, prices: [0])
    other_ticket_type = @event2.ticket_types.first
    attributes = {
      'id' => other_ticket_type.id.to_s,
      '_destroy' => '1'
    }

    assert @event1.reject_ticket_type_nested_attributes?(attributes),
           'reject_if must not skip association check just because _destroy is present'
    assert @event1.update_attributes(ticket_types_attributes: { '0' => attributes })
    assert TicketType.and(id: other_ticket_type.id).exists?,
           'ticket type from another event must not be destroyed'
  end

  test 'ignores nested attributes for ticket type from another event' do
    create_event(as: :event1, prices: [0])
    create_event(as: :event2, prices: [0])
    other_ticket_type = @event2.ticket_types.first

    assert @event1.update_attributes(ticket_types_attributes: {
                                       '0' => {
                                         'id' => other_ticket_type.id.to_s,
                                         'name' => 'Hijacked pass',
                                         'quantity' => 1,
                                         'price' => 0
                                       }
                                     })

    refute @event1.reload.ticket_types.and(id: other_ticket_type.id).exists?
    refute_equal 'Hijacked pass', other_ticket_type.reload.name
  end

  # ═══════════════════════════════════════════════════════════════════════════
  # Slots
  # ═══════════════════════════════════════════════════════════════════════════

  test 'nil slots is saved as 1' do
    covers 'events/places-default-one@792820'
    create_event(prices: [0], capacity: 10)
    ticket_type = @event.ticket_types.first
    ticket_type.quantity = 10
    ticket_type.slots = nil

    assert ticket_type.save!
    assert_equal 1, ticket_type.reload.slots
    assert_equal 10, ticket_type.number_of_tickets_available_in_single_purchase
  end

  test 'rejects negative slots' do
    create_event(prices: [0])
    ticket_type = @event.ticket_types.first
    ticket_type.slots = -1

    refute ticket_type.valid?
    assert_includes ticket_type.errors[:slots], 'cannot be negative'
  end

  test 'availability of every ticket type reads the ticket types once rather than once per type sold' do
    create_event(prices: [0] * 10, capacity: 100)
    @event.ticket_types.each { |ticket_type| ticket_type.tickets.create!(event: @event, payment_completed: true) }
    event = Event.find(@event.id)

    availability = places_remaining = nil
    commands = mongo_commands_during do
      # As the event page's structured data does: each type's availability while iterating the types
      availability = event.ticket_types.map(&:number_of_tickets_available_in_single_purchase)
      places_remaining = event.places_remaining
    end

    assert_equal 10, availability.size
    assert_equal 90, places_remaining
    assert_operator commands.count { |c| c['find'] == 'ticket_types' }, :<=, 2
  end

  test 'event places remaining uses slots rather than ticket count' do
    covers 'events/capacity-counts-places@086260'
    create_event(prices: [0], capacity: 10)
    ticket_type = @event.ticket_types.first
    ticket_type.set(slots: 2, quantity: 10)
    ticket_type.tickets.create!(event: @event, payment_completed: true)
    ticket_type.tickets.create!(event: @event, payment_completed: true, made_available_at: Time.now)

    assert_equal 8, @event.places_remaining
    assert_equal 2, @event.slots_taken
  end

  test 'add-on tickets with 0 slots do not reduce event capacity' do
    covers 'events/zero-place-add-ons@92caf1'
    create_event(prices: [0], capacity: 1)
    main = @event.ticket_types.first
    main.set(quantity: 10, slots: 1)
    addon = FactoryBot.create(:ticket_type, event: @event, quantity: 10, slots: 0)

    main.tickets.create!(event: @event, payment_completed: true)
    addon.tickets.create!(event: @event, payment_completed: true)

    assert_equal 1, @event.slots_taken
    assert_equal 0, @event.places_remaining
    assert main.reload.sold_out?
    refute addon.reload.sold_out?
    assert_equal 9, addon.number_of_tickets_available_in_single_purchase
  end

  test 'couples tickets take two places from event capacity' do
    covers 'events/two-place-couples-tickets@91e78e'
    create_event(prices: [0], capacity: 3)
    ticket_type = @event.ticket_types.first
    ticket_type.set(slots: 2, quantity: 10)

    assert_equal 1, ticket_type.number_of_tickets_available_in_single_purchase

    ticket_type.tickets.create!(event: @event, payment_completed: true)

    assert_equal 1, @event.places_remaining
    assert_equal 0, ticket_type.reload.number_of_tickets_available_in_single_purchase
    assert ticket_type.sold_out?
  end

  test 'ticket group places remaining uses slots' do
    covers 'events/capacity-counts-places@086260'
    create_event(prices: [0])
    ticket_group = @event.ticket_groups.create!(name: 'Saturday', capacity: 3)
    ticket_type = @event.ticket_types.first
    ticket_type.set(ticket_group_id: ticket_group.id, slots: 2, quantity: 10)

    assert_equal 1, ticket_type.number_of_tickets_available_in_single_purchase

    ticket_type.tickets.create!(event: @event, payment_completed: true)

    assert_equal 1, ticket_group.places_remaining
    assert_equal 2, ticket_group.slots_taken
    assert_equal 0, ticket_type.reload.number_of_tickets_available_in_single_purchase
  end

  test 'add-on tickets with 0 slots do not reduce ticket group capacity' do
    covers 'events/zero-place-add-ons@92caf1'
    create_event(prices: [0])
    ticket_group = @event.ticket_groups.create!(name: 'Saturday', capacity: 1)
    main = @event.ticket_types.first
    main.set(ticket_group_id: ticket_group.id, quantity: 10, slots: 1)
    addon = FactoryBot.create(:ticket_type, event: @event, ticket_group: ticket_group, quantity: 10, slots: 0)

    main.tickets.create!(event: @event, payment_completed: true)
    addon.tickets.create!(event: @event, payment_completed: true)

    assert_equal 1, ticket_group.slots_taken
    assert_equal 0, ticket_group.places_remaining
    assert main.reload.sold_out?
    refute addon.reload.sold_out?
  end

  test 'creating a ticket refreshes remaining and sold_out? on the same event' do
    create_event(prices: [0], capacity: 1)
    ticket_type = @event.ticket_types.first
    ticket_type.set(quantity: 1)

    assert_equal 1, ticket_type.remaining
    refute @event.sold_out?

    ticket_type.tickets.create!(event: @event, payment_completed: true)

    assert_equal 0, ticket_type.remaining
    assert @event.sold_out?
    refute @event.ticket_type_waitlists_available?
  end

  test 'restoring a ticket refreshes remaining and sold_out? on the same event' do
    create_event(prices: [0], capacity: 1)
    ticket_type = @event.ticket_types.first
    ticket_type.set(quantity: 1)
    ticket = ticket_type.tickets.create!(event: @event, payment_completed: true)
    ticket.destroy

    assert_equal 1, ticket_type.remaining
    refute @event.sold_out?

    ticket.restore

    assert_equal 0, ticket_type.remaining
    assert @event.sold_out?
  end

  test 'destroying a ticket type refreshes sold_out? on the same event' do
    create_event(prices: [0, 0])
    sold_out_type, available_type = @event.ticket_types.to_a
    sold_out_type.set(quantity: 1)
    available_type.set(quantity: 1)
    sold_out_type.tickets.create!(event: @event, payment_completed: true)

    refute @event.sold_out?

    available_type.destroy

    assert @event.sold_out?
  end

  test 'duplicating an event copies ticket type slots' do
    create_event(prices: [0])
    @event.ticket_types.first.set(slots: 2)

    duplicate = @event.duplicate!(@account)

    assert_equal 2, duplicate.ticket_types.first.slots
  end

  # ═══════════════════════════════════════════════════════════════════════════
  # Quantity formula in description
  # ═══════════════════════════════════════════════════════════════════════════

  def create_role_balance_event(follower_description: '[=Leader*1.1:15]', follower_quantity: 80)
    create_event(prices: [0])
    @leader = @event.ticket_types.first
    @leader.set(name: 'Leader', quantity: 50)
    @follower = FactoryBot.create(
      :ticket_type,
      event: @event,
      name: 'Follower',
      quantity: follower_quantity,
      description: follower_description
    )
    @event.reload
    @leader = @event.ticket_types.detect { |ticket_type| ticket_type.name == 'Leader' }
    @follower = @event.ticket_types.detect { |ticket_type| ticket_type.name == 'Follower' }
  end

  test 'public_description strips a valid quantity formula' do
    covers 'events/formula-stripped-from-description@203280'
    ticket_type = TicketType.new(description: 'For followers only [=Leader*1.1:15]')

    assert_equal 'For followers only', ticket_type.public_description
  end

  test 'public_description is blank when the description is only a formula' do
    covers 'events/formula-stripped-from-description@203280'
    ticket_type = TicketType.new(description: '[=Leader*1.1:15]')

    assert_nil ticket_type.public_description
  end

  test 'public_description keeps invalid formula-like text' do
    ticket_type = TicketType.new(description: 'See notes [=Leader]')

    assert_equal 'See notes [=Leader]', ticket_type.public_description
    assert_nil ticket_type.quantity_formula
  end

  test 'quantity formula requires a non-whitespace name' do
    ticket_type = TicketType.new(name: 'Follower', quantity: 80, description: '[= *1.1:15]')

    assert_nil ticket_type.quantity_formula
    assert_equal 80, ticket_type.effective_quantity
    assert_equal '[= *1.1:15]', ticket_type.public_description
  end

  test 'quantity formula rejects a non-finite multiplier' do
    ticket_type = TicketType.new(name: 'Follower', quantity: 80, description: "[=Leader*#{'9' * 400}:15]")

    assert_nil ticket_type.quantity_formula
    assert_equal 80, ticket_type.effective_quantity
    assert_equal "[=Leader*#{'9' * 400}:15]", ticket_type.public_description
  end

  test 'quantity formula uses the minimum when no matching tickets have sold' do
    covers 'events/formula-max-capped-by-quantity@7bbe37', 'events/formula-multiplier-and-minimum@823c65', 'events/formula-leader-follower-example@7eec11'
    create_role_balance_event

    assert_equal 15, @follower.effective_quantity
    assert_equal 15, @follower.remaining
    refute @follower.sold_out?
  end

  test 'quantity formula releases more tickets as matching types sell' do
    covers 'events/formula-max-capped-by-quantity@7bbe37', 'events/formula-multiplier-and-minimum@823c65', 'events/formula-leader-follower-example@7eec11'
    create_role_balance_event
    20.times { @leader.tickets.create!(event: @event, payment_completed: true) }
    @event.reload
    @follower = @event.ticket_types.detect { |ticket_type| ticket_type.name == 'Follower' }

    assert_equal 22, @follower.effective_quantity
    assert_equal 22, @follower.remaining
  end

  test 'quantity formula never exceeds the ticket type quantity' do
    covers 'events/formula-max-capped-by-quantity@7bbe37', 'events/formula-leader-follower-example@7eec11'
    create_role_balance_event(follower_quantity: 18)
    20.times { @leader.tickets.create!(event: @event, payment_completed: true) }
    @event.reload
    @follower = @event.ticket_types.detect { |ticket_type| ticket_type.name == 'Follower' }

    assert_equal 18, @follower.effective_quantity
    assert_equal 18, @follower.remaining
  end

  test 'quantity formula without a minimum starts at zero' do
    covers 'events/formula-multiplier-and-minimum@823c65'
    create_role_balance_event(follower_description: '[=Leader*1.1]')

    assert_equal 0, @follower.effective_quantity
    assert_equal 0, @follower.remaining
    assert @follower.sold_out?
  end

  test 'quantity formula sums all other types whose names include the token' do
    covers 'events/formula-matches-other-types-by-substring@76cbac'
    create_role_balance_event
    early = FactoryBot.create(:ticket_type, event: @event, name: 'Leader early bird', quantity: 20)
    3.times { @leader.tickets.create!(event: @event, payment_completed: true) }
    7.times { early.tickets.create!(event: @event, payment_completed: true) }
    @event.reload
    @follower = @event.ticket_types.detect { |ticket_type| ticket_type.name == 'Follower' }

    assert_equal 15, @follower.effective_quantity

    10.times { early.tickets.create!(event: @event, payment_completed: true) }
    @event.reload
    @follower = @event.ticket_types.detect { |ticket_type| ticket_type.name == 'Follower' }

    assert_equal 22, @follower.effective_quantity
  end

  test 'quantity formula matches names whatever their case' do
    covers 'events/formula-matches-other-types-by-substring@76cbac'
    create_role_balance_event(follower_description: '[=leader*1.1:15]')
    @leader.set(name: 'LEADER')
    20.times { @leader.tickets.create!(event: @event, payment_completed: true) }
    @event.reload
    @follower = @event.ticket_types.detect { |ticket_type| ticket_type.name == 'Follower' }

    assert_equal 22, @follower.effective_quantity
  end

  test 'ticket types with the same quantity formula each get their own cap' do
    covers 'events/formula-separate-caps@dae08f'
    create_role_balance_event
    second_follower = FactoryBot.create(:ticket_type, event: @event, name: 'Second follower', quantity: 80, description: '[=Leader*1.1:15]')
    15.times { @follower.tickets.create!(event: @event, payment_completed: true) }
    @event.reload
    @follower = @event.ticket_types.detect { |ticket_type| ticket_type.name == 'Follower' }
    second_follower = @event.ticket_types.detect { |ticket_type| ticket_type.id == second_follower.id }

    assert_equal 15, @follower.effective_quantity
    assert_equal 0, @follower.remaining
    assert @follower.sold_out?
    assert_equal 15, second_follower.effective_quantity
    assert_equal 15, second_follower.remaining
    refute second_follower.sold_out?
  end

  test 'quantity formula does not count the type it is written on' do
    covers 'events/formula-matches-other-types-by-substring@76cbac'
    create_event(prices: [0])
    ticket_type = @event.ticket_types.first
    ticket_type.set(name: 'Leader', quantity: 10)
    5.times { ticket_type.tickets.create!(event: @event, payment_completed: true) }
    ticket_type.set(description: '[=Leader*1.1:0]')

    assert_equal 0, ticket_type.effective_quantity
    assert_equal(-5, ticket_type.remaining)
  end

  test 'invalid quantity formula leaves quantity unchanged' do
    create_role_balance_event(follower_description: 'Bring shoes [=Leader]')

    assert_equal 80, @follower.effective_quantity
    assert_equal 80, @follower.remaining
    assert_equal 'Bring shoes [=Leader]', @follower.public_description
  end

  test 'quantity formula accepts spaces inside the suffix' do
    create_role_balance_event(follower_description: '[=Leader * 1.1 : 15]')

    assert_equal({ name: 'Leader', multiplier: 1.1, min: 15 }, @follower.quantity_formula)
    assert_equal 15, @follower.effective_quantity
  end

  test 'selling a linked ticket type can unsell-out a formula ticket type' do
    create_role_balance_event(follower_description: '[=Leader*1.1]', follower_quantity: 10)
    assert @follower.sold_out?

    @leader.tickets.create!(event: @event, payment_completed: true)
    @event.reload
    @follower = @event.ticket_types.detect { |ticket_type| ticket_type.name == 'Follower' }

    refute @follower.sold_out?
    assert_equal 1, @follower.remaining
    refute @follower.sold_out_cache
  end

  test 'quantity formula counts a held ticket only once its order is paid, then emails the waitlist' do
    covers 'events/formula-counts-confirmed-only@b492ab'
    create_role_balance_event(follower_description: '[=Leader*1]')
    @event.set(allow_ticket_type_waitlists: true)
    @leader.set(price: 10)
    waiter = FactoryBot.create(:account)
    TicketTypeWaitship.create!(ticket_type: @follower, account: waiter)
    follower = -> { Event.find(@event.id).ticket_types.find(@follower.id) }

    # The first attempt is never paid for, the second is
    _abandoned, order = Array.new(2) do
      Order.create!(event: @event, account: FactoryBot.create(:account), value: 10, currency: @event.currency, payment_completed: false).tap do |held|
        held.tickets.create!(event: @event, account: held.account, ticket_type: @leader, price: 10)
      end
    end
    refute order.tickets.first.payment_completed?
    # Held tickets still take places of their own type
    assert_equal 48, Event.find(@event.id).ticket_types.find(@leader.id).remaining
    assert_equal 0, follower.call.effective_quantity
    assert_equal 0, Event.preload_stats(Event.and(id: @event.id)).first.ticket_types.find(@follower.id).effective_quantity
    assert follower.call.sold_out_cache
    Delayed::Job.delete_all

    Order.find(order.id).complete_or_restore

    assert_equal 1, follower.call.effective_quantity
    assert_equal false, follower.call.sold_out_cache
    emails = emails_sent_by_jobs(:send_ticket_type_waitlist_tickets_available).select { |email| email.recipients.any? }
    assert_equal [[waiter.email]], emails.map(&:recipients)
  end

  test 'quantity formula counts free and complimentary tickets' do
    covers 'events/formula-counts-confirmed-only@b492ab'
    create_role_balance_event(follower_description: '[=Leader*1]')
    @leader.tickets.create!(event: @event, account: FactoryBot.create(:account))
    assert_equal 1, Event.find(@event.id).ticket_types.find(@follower.id).effective_quantity

    @leader.set(price: 10)
    Ticket.create!(event: Event.find(@event.id), ticket_type: TicketType.find(@leader.id), account: FactoryBot.create(:account), complimentary: true)
    assert_equal 2, Event.find(@event.id).ticket_types.find(@follower.id).effective_quantity
  end

  test 'duplicating an event copies a quantity formula description' do
    create_role_balance_event
    duplicate = @event.duplicate!(@account)
    follower = duplicate.ticket_types.detect { |ticket_type| ticket_type.name == 'Follower' }

    assert_equal '[=Leader*1.1:15]', follower.description
    assert_equal 15, follower.effective_quantity
  end
end

