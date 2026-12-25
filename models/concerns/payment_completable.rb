module PaymentCompletable
  extend ActiveSupport::Concern

  # Whether a record that's paid for (an order, ticket, donation, gathering payment, boost or contribution) has been
  # paid. Nil becomes false (CoreExtensions), so `incomplete` finds every unpaid record
  included do
    field :payment_completed, type: Mongoid::Boolean
  end

  class_methods do
    def complete
      self.and(payment_completed: true)
    end

    def incomplete
      self.and(payment_completed: false)
    end
  end

  def complete?
    payment_completed
  end

  def incomplete?
    !payment_completed
  end
end
