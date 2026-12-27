module OrderFields
  extend ActiveSupport::Concern

  included do
    # refund_contacts: who Order.refund_destroyed emails if the refund fails, rather than the event's contacts now
    attr_accessor :prevent_refund, :cohost, :refund_contacts

    field :value, type: Float
    field :original_description, type: String
    field :percentage_discount, type: Integer
    field :percentage_discount_monthly_donor, type: Integer
    field :application_fee_amount, type: Float
    field :application_fee_paid_to_dandelion, type: Mongoid::Boolean
    field :currency, type: String
    field :opt_in_organisation, type: Mongoid::Boolean
    field :opt_in_facilitator, type: Mongoid::Boolean
    field :credit_applied, type: Float
    # The rates the credit balance was converted at to work out credit_applied ({ 'EUR_GBP' => 0.8 }), or nil if it was
    # all in one currency, for checking it again if the payment is late (OrderLatePayments)
    field :credit_exchange_rates, type: Hash
    field :fixed_discount_applied, type: Float
    field :organisation_revenue_share, type: Float
    field :hear_about, type: String
    field :via, type: String
    field :http_referrer, type: String
    field :message_ids, type: String
    field :answers, type: Array
    field :transferred, type: Mongoid::Boolean
    field :restored, type: Mongoid::Boolean
    field :completing_at, type: Time
    field :completed_at, type: Time
    # Set on orders made through the MCP server: the agent's retry key, and where the buyer pays
    field :idempotency_key, type: String
    field :checkout_url, type: String

    field :donation_via_modal, type: Mongoid::Boolean

    before_validation do
      self.answers = nil unless answers&.any? { |_q, a| a.present? }
      # Orders created complete (free ones) are completed now; the rest are stamped by payment_completed!. Only new
      # orders, so saving an older order doesn't make it look newly completed
      self.completed_at ||= Time.now if new_record? && payment_completed
    end
  end

  def metadata
    order = self
    metadata_hash = {
      de_event_id: event.id,
      de_order_id: order.id,
      de_account_id: order.account_id,
      de_account_name: order.account.name,
      de_account_email: order.account.email,
      de_donation_revenue: order.donation_revenue,
      de_donation_to_dandelion: order.application_fee_paid_to_dandelion,
      de_ticket_revenue: order.ticket_revenue,
      de_discounted_ticket_revenue: order.discounted_ticket_revenue,
      de_percentage_discount: order.percentage_discount,
      de_percentage_discount_monthly_donor: order.percentage_discount_monthly_donor,
      de_credit_applied: order.credit_applied,
      de_fixed_discount_applied: order.fixed_discount_applied
    }

    if event&.organisation&.event_questions_to_include_in_metadata.present? && order.answers.present?
      questions_to_include = event.organisation.event_questions_to_include_in_metadata

      order.answers.each do |question, answer|
        next unless question && answer && questions_to_include.include?(question)

        # Extract question text (remove formatting like <options>, [options], etc.)
        question_text = Questions.extract_question_text(question)
        question_text = question_text.gsub(/^#\s*/, '') # Remove markdown headers
        question_text = question_text.strip.chomp('*') # Remove trailing asterisk if required

        # Parameterize the question text for use as metadata key
        # Truncate by word count to avoid cutting words in half
        parameterized = question_text.parameterize(separator: '_')
        words = parameterized.split('_')
        parameterized = words.first(5).join('_') if words.length > 5

        # Format answer for metadata (handle arrays for multiple checkboxes)
        answer_value = answer.is_a?(Array) ? answer.join(', ') : answer.to_s

        metadata_hash[:"de_question_#{parameterized}"] = answer_value
      end
    end

    stripe_metadata(metadata_hash)
  end

  # Stripe refuses metadata keys over 40 characters and values over 500, and the buyer's name and answers have no such
  # limit, so they're cut to fit rather than failing the checkout. Two long keys can cut to the same one (questions
  # that start alike), so a key that's taken ends _2, _3... instead, rather than one answer overwriting the other
  STRIPE_METADATA_MAX_KEY_LENGTH = 40
  STRIPE_METADATA_MAX_VALUE_LENGTH = 500

  def stripe_metadata(hash)
    hash.each_with_object({}) do |(key, value), metadata|
      cut = key.to_s[0, STRIPE_METADATA_MAX_KEY_LENGTH]
      key = cut
      n = 1
      while metadata.key?(key.to_sym)
        n += 1
        suffix = "_#{n}"
        key = cut[0, STRIPE_METADATA_MAX_KEY_LENGTH - suffix.length] + suffix
      end
      metadata[key.to_sym] = value.is_a?(String) ? value[0, STRIPE_METADATA_MAX_VALUE_LENGTH] : value
    end
  end
end
