module StripeCheckout
  PAID_EVENT_TYPES = %w[checkout.session.completed checkout.session.async_payment_succeeded].freeze
  PAID_STATUSES = %w[paid no_payment_required].freeze

  def self.paid_session(event)
    return unless PAID_EVENT_TYPES.include?(event['type'])

    session = event['data']['object']
    session if PAID_STATUSES.include?(session['payment_status'])
  end

  # The record of scope (with session_id and payment_completed fields) that event's paid checkout pays for, marked paid,
  # or nil if it's no checkout of scope's, isn't paid or was already completed. Claimed atomically, so of any number of
  # deliveries of the same event at once only one gets it, to send its emails
  def self.complete(scope, event)
    return unless (session = paid_session(event))

    scope.and(session_id: session.id, payment_completed: false)
         .find_one_and_update({ '$set' => { payment_completed: true, updated_at: Time.now } }, return_document: :after)
  end
end
