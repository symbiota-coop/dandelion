module OrganisationEvm
  extend ActiveSupport::Concern

  def check_evm_account
    evm_transactions.each do |token, amount|
      @order = orders.find_incomplete_including_deleted(currency: token, evm_value: amount)
      next unless @order

      @order.complete_or_restore(error_context: { order_id: @order.id.to_s })
    end
  end
end
