# Models with a currency field: currencies gives the options for its select (select_block :currency, and dadmin's
# select for it, as CoreExtensions.select_method_for? looks for it). A model taking fewer currencies overrides it
module Currencies
  extend ActiveSupport::Concern

  class_methods do
    def currencies
      CURRENCY_OPTIONS
    end
  end
end
