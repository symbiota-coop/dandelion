# Payments that arrive once the order's hold has run out and the hourly errands have deleted it
# (Order.destroy_expired_holds). That gave its credit and its discount code's use back, so before the order is restored
# they're checked again, as they were when it was booked. If they've been taken since, the payment, which was for the
# discounted price, is refunded and the order stays deleted. A payment that can't be refunded here (crypto, Open
# Collective, instalments, or the provider refuses) restores the order anyway, so no one pays and gets nothing, and the
# organisers are told
module OrderLatePayments
  extend ActiveSupport::Concern

  included do
    # When the order's late payment was turned down. Set before the refund is asked for, and never claimed again
    # (Order#complete_or_restore), so whatever happens then, the payment is refunded once at most
    field :declined_at, type: Time
  end

  # Whether the order was restored, and so should be completed. If not, its payment has been refunded
  def restore_for_late_payment
    # Checked and taken back while holding the locks a booking does, so payments and bookings at once can't both have them
    taken = RecordLock.hold(*late_payment_locks) do
      discounts_taken.tap { |discounts| restore_with_tickets if discounts.empty? }
    end
    return true if taken.empty?

    set(declined_at: Time.now)
    refunded, error = refund_late_payment
    unless refunded
      restore_with_tickets
      set(declined_at: nil)
    end
    reporting_late_payment_errors { notify_buyer_of_declined_payment(taken) } if refunded
    reporting_late_payment_errors { notify_organisers_of_late_payment(taken, refunded: refunded, error: error) }
    !refunded
  end

  private

  # In the order OrderBuilder#booking_locks takes them. None for an order with nothing to check
  def late_payment_locks
    return [] unless uses_credit? || discount_code_id

    [event, discount_code, (credit_organisationship if uses_credit?)].compact
  end

  def uses_credit?
    credit_applied.to_f.positive?
  end

  def credit_organisationship
    event.organisation.organisationships.find_by(account: account) if account
  end

  def credit_available?
    credit_organisationship&.covers_credit?(Money.new(credit_applied * 100, currency), exchange_rates: credit_exchange_rates)
  end

  # Which of :credit and :discount_code the order used and can't have back. The order is deleted, so it isn't counted
  # itself. A code that has been deleted can't be used either
  def discounts_taken
    taken = []
    taken << :credit if uses_credit? && !credit_available?
    taken << :discount_code if discount_code_id && (discount_code.nil? || discount_code.exhausted?(excluding: self))
    taken
  end

  # Whether the payment was refunded, and if not, the error, if there was one. Not Order#refund, which is for completed
  # orders, and whose emails don't say why
  def refund_late_payment
    return [false, nil] unless refundable?

    error = nil
    payment_method.refund.call(self, refund_application_fee: application_fee_amount.to_f.positive?, on_error: ->(e) { error = e })
    [error.nil?, error]
  rescue StandardError => e
    ErrorReporting.capture_exception(e, context: { order_id: id.to_s })
    [false, e]
  end

  # By now the payment is settled, so an email that fails is reported rather than raised
  def reporting_late_payment_errors
    yield
  rescue StandardError => e
    ErrorReporting.capture_exception(e, context: { order_id: id.to_s })
  end
end
