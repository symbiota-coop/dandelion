class TicketGroup
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  belongs_to_without_parent_validation :event

  field :name, type: String
  field :capacity, type: Integer

  has_many :ticket_types, dependent: :nullify

  def tickets
    Ticket.and(:ticket_type_id.in => ticket_types.pluck(:id))
  end

  validates_presence_of :name, :capacity

  before_validation do
    errors.add(:event, I18n.t('models.ticket_group.event_cannot_be_changed')) if persisted? && event_id_changed?
    errors.add(:capacity, I18n.t('models.ticket_group.capacity_must_not_be_0')) if capacity && capacity < 0
  end

  after_save do
    # Nested attributes save every ticket group on the event form, changed or not
    event.refresh_sold_out_cache_and_notify_waitlist if event && previous_changes.any?
  end
  after_destroy do
    event.refresh_sold_out_cache_and_notify_waitlist if event && !event.flagged_for_destroy?
  end

  def slots_taken
    return tickets.and(made_available_at: nil).slots_taken unless event

    # From to_a, as in Event#slots_taken
    ticket_types_by_id = event.ticket_types.to_a.select { |ticket_type| ticket_type.ticket_group_id == id }.index_by(&:id)
    event.ticket_counts.sum do |type_id, count|
      next 0 unless (ticket_type = ticket_types_by_id[type_id])

      count * ticket_type.slots
    end
  end

  def places_remaining
    capacity - slots_taken
  end
end
