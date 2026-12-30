# Payments that arrive once the order's hold has run out and the hourly errands have deleted it
# (Order.destroy_expired_holds). That gave its discount code's use back, so before the order is restored the code is
# checked again, as it was when it was booked. If it's been taken since, the payment, which was for the discounted price,
# is refunded and the order stays deleted. A payment that can't be refunded here (crypto, Open Collective, instalments,
# or the provider refuses) restores the order anyway, so no one pays and gets nothing, and the organisers are told
module OrderLatePayments
  extend ActiveSupport::Concern

  # How long an order can be claimed (completing_at) before whatever claimed it must have died: much longer than a
  # provider takes to answer, or give up on, a refund
  INTERRUPTED_AFTER = 15.minutes

  included do
    # When the order's late payment was turned down. Set before the refund is asked for, and never claimed again
    # (Order#complete_or_restore), so whatever happens then, the payment is refunded once at most
    field :declined_at, type: Time
    # Set with declined_at, by code that ends the claim (completing_at) once the refund goes through, so a claim that's
    # still there means it was interrupted. Orders declined before that (December 2026) kept their claim when they were
    # refunded, and don't have this, so what became of their payment isn't known here
    field :refund_tracked, type: Mongoid::Boolean
  end

  # What became of a payment that arrived for a deleted, unpaid order: it's being processed (restored or refunded), that was
  # interrupted, it was refunded, or it may have been (refund_tracked). Nil if none has, so an admin can restore the order
  def late_payment_state
    return unless deleted? && incomplete?
    return (:refunded if declined_at) unless completing_at
    return :processing unless completing_at < INTERRUPTED_AFTER.ago

    declined_at && !refund_tracked ? :maybe_refunded : :interrupted
  end

  # Whether the order was restored, and so should be completed. If not, its payment has been refunded
  def restore_for_late_payment
    # Checked and taken back while holding the locks a booking does, so payments and bookings at once can't both have it
    taken = RecordLock.hold(*late_payment_locks) do
      discount_code_taken?.tap { |code_taken| restore_with_tickets unless code_taken }
    end
    return true unless taken

    set(declined_at: Time.now, refund_tracked: true)
    refunded, error = refund_late_payment
    if refunded
      # The claim is over: declined_at without it says the refund went through (late_payment_state)
      unset(:completing_at)
    else
      restore_with_tickets
      set(declined_at: nil)
    end
    reporting_late_payment_errors { notify_buyer_of_declined_payment } if refunded
    reporting_late_payment_errors { notify_organisers_of_late_payment(refunded: refunded, error: error) }
    !refunded
  end

  private

  # In the order OrderBuilder#booking_locks takes them. None for an order with nothing to check
  def late_payment_locks
    return [] unless discount_code_id

    [event, discount_code].compact
  end

  # Whether the order used a discount code it can't have back. The order is deleted, so it isn't counted itself. A code
  # that has been deleted can't be used either
  def discount_code_taken?
    discount_code_id.present? && (discount_code.nil? || discount_code.exhausted?(excluding: self))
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
