class TicketTypeWaitship
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  belongs_to_without_parent_validation :account
  belongs_to_without_parent_validation :ticket_type

  validates_uniqueness_of :account, scope: :ticket_type

  validate :eligible_for_ticket_type_waitlist, on: :create

  after_create do
    ticket_type.refresh_sold_out_cache_and_notify_waitlist if ticket_type
    send_notification if ticket_type&.event&.send_order_notifications
  end

  def send_notification
    event = ticket_type.event
    Mailer.deliver(
      :waitlist,
      to: event.event_facilitators,
      subject: -> { I18n.t('models.ticket_type_waitship.waitlist_subject', event_name: event.name) },
      locals: { account: account, event: event, ticket_type: ticket_type }
    )
  end
  handle_asynchronously :send_notification

  private

  # Matches checkout UX: join only when sales are open but this ticket type has no checkout availability.
  def eligible_for_ticket_type_waitlist
    return unless ticket_type

    event = ticket_type.event

    unless event&.allow_ticket_type_waitlists?
      errors.add(:base, I18n.t('models.ticket_type_waitship.base_ticket_type_waitlists_are_not_enabled_for'))
      return
    end

    if ticket_type.sales_ended?
      errors.add(:base, I18n.t('models.ticket_type_waitship.base_sales_are_closed_for_this_ticket'))
      return
    end

    if event&.sales_closed_due_to_event_end?
      errors.add(:base, I18n.t('models.ticket_type_waitship.base_sales_are_closed_for_this_ticket'))
      return
    end

    if ticket_type.number_of_tickets_available_in_single_purchase.to_i.positive?
      errors.add(:base, I18n.t('models.ticket_type_waitship.base_this_ticket_type_is_not_sold_out'))
      return
    end
  end
end
