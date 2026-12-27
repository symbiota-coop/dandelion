# Converts at exchange rates recorded earlier, and at Money.default_bank's now for any not recorded, which it records.
# So a calculation can be made again later at the rates it was first made at (Organisationship#credit_balance_in)
class RecordedRatesBank < Money::Bank::VariableExchange
  # { 'EUR_GBP' => 0.8 }: pounds to the euro
  attr_reader :recorded_rates

  def initialize(recorded_rates = nil)
    super()
    @recorded_rates = recorded_rates.to_h.dup
    # Now, as it's this bank itself inside Money.with_bank
    @current_bank = Money.default_bank
  end

  def get_rate(iso_from, iso_to, *)
    key = "#{iso_from}_#{iso_to}"
    @recorded_rates[key] || @current_bank.get_rate(iso_from, iso_to)&.tap { |rate| @recorded_rates[key] = rate }
  end
end
