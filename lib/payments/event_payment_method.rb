class EventPaymentMethod
  @all = []

  # The least each provider takes, below which it refuses the payment: Stripe's minimum charge amounts
  # (https://docs.stripe.com/currencies#minimum-and-maximum-charge-amounts), and GoCardless's per payment
  # (https://support.gocardless.com/hc/en-gb/articles/115000309245-Transaction-limits)
  STRIPE_MINIMUM_CHARGES = {
    'USD' => 0.5, 'AUD' => 0.5, 'CAD' => 0.5, 'CHF' => 0.5, 'DKK' => 2.5, 'EUR' => 0.5, 'GBP' => 0.3,
    'MXN' => 10, 'NOK' => 3, 'NZD' => 0.5, 'PLN' => 2, 'SEK' => 3, 'SGD' => 0.5
  }.freeze
  GOCARDLESS_MINIMUM_PAYMENTS = { 'GBP' => 1, 'EUR' => 1 }.freeze

  class << self
    attr_accessor :all
  end

  attr_accessor :name, :label, :outline, :visible, :event_condition, :org_condition, :process, :partial,
                :provider_name, :badge_text, :identity_fields,
                :payment_id_field, :refund, :purchase_errors, :card, :complimentary, :platform_donations,
                :contribution_reminder, :redirect

  # The advice for a provider's errors that lock an event: set as a lambda, so it's translated when it's read
  def dashboard_help
    @dashboard_help&.call
  end

  def initialize(name, options = {})
    @name = name
    @label = options[:label] || name.capitalize
    @outline = options.fetch(:outline, true)
    @visible = options.fetch(:visible, false)
    @event_condition = options[:event_condition] || ->(_event) { true }
    @org_condition = options[:org_condition]
    @process = options[:process]
    @partial = options[:partial]
    @order_currency = options[:order_currency]
    @provider_name = options[:provider_name]
    @badge = options.fetch(:badge, true)
    @badge_text = options[:badge_text]
    @payment_id_field = options[:payment_id_field]
    @identity_fields = Array(options[:identity_fields] || @payment_id_field)
    @refund = options[:refund]
    @purchase_errors = options[:purchase_errors] || {}
    @card = options.fetch(:card, false)
    @complimentary = options.fetch(:complimentary, false)
    @platform_donations = options.fetch(:platform_donations, false)
    # Whether paying means following a link to the provider (redirect_url or session_url),
    # so that someone other than the payer, like an agent, can start the payment. Not
    # GoCardless instalments, which signs the buyer up to a monthly plan they haven't chosen
    @redirect = options.fetch(:redirect, false)
    @dashboard_help = options[:dashboard_help]
    @contribution_reminder = options[:contribution_reminder]
    @contribution_reminder_label = options[:contribution_reminder_label]
    # ->(event, currency) { the least the provider takes for event's orders, or nil }
    @minimum_amount = options[:minimum_amount]
    self.class.all << self
  end

  def self.object(name)
    all.find { |pm| pm.name == name.to_s }
  end

  def self.for_record(record)
    all.find { |pm| pm.matches?(record) }
  end

  def self.badge_for(record)
    all.each do |pm|
      next unless pm.matches?(record)

      badge = pm.badge(record)
      return badge if badge
    end
    nil
  end

  def self.contribution_reminder?(org)
    all.any? { |pm| pm.contribution_reminder?(org) }
  end

  def self.contribution_reminder_label(org)
    all.each do |pm|
      next unless pm.contribution_reminder?(org)
      return pm.contribution_reminder_label
    end
    nil
  end

  def contribution_reminder_label
    @contribution_reminder_label || provider_name
  end

  def self.platform_donation_names
    all.select(&:platform_donations).map(&:name)
  end

  def self.platform_donations_available?(event)
    all.any? { |pm| pm.platform_donations && pm.available?(event) }
  end

  def self.purchase_error_for(error)
    all.each do |pm|
      pm.purchase_errors.each do |klass, spec|
        next unless error.is_a?(klass)

        resolved = spec.respond_to?(:call) ? spec.call(error) : spec
        action, help = resolved.is_a?(Array) ? resolved : [resolved, :default]
        help = pm.dashboard_help if help == :default
        return { method: pm, action: action, help: help, provider: pm.provider_name }
      end
    end
    nil
  end

  # An error's message for the purchase_failed email and the event's locked_error. A GoCardless error's message alone
  # is just "Validation failed", so it gets the fields it rejected and its request id. Stripe's permission errors quote
  # the end of the key used, which can be Dandelion's own, so it's left out
  def self.purchase_error_message(error)
    return error.message.gsub(/ '[sr]k_(live|test)_[^']*'/, '') if error.is_a?(::Stripe::PermissionError)
    return error.message unless error.is_a?(GoCardlessPro::Error)

    message = error.message
    if error.errors.any?
      message += ': ' + error.errors.map { |err|
        detail = "#{err['field'] || err['reason']} #{err['message']}"
        err['request_pointer'] ? "#{detail} (#{err['request_pointer']})" : detail
      }.join('; ')
    end
    message += "\nRequest ID: #{error.request_id}" if error.request_id
    message
  end

  # GoCardless refusing a payment's amount (an order Quote let through, as its minimum changed) is no fault of the
  # organisation's setup, so the failed purchase email doesn't send them to their dashboard
  def self.gocardless_validation_error(error)
    amount = error.errors.any? { |err| err['request_pointer'].to_s.end_with?('/amount') }
    amount ? [:notify, false] : :notify
  end

  # The parameters of a Stripe Checkout session that carry what the buyer entered (their name and answers in the
  # metadata, their email, the utm values in the success URL)
  STRIPE_BUYER_PARAMS = %w[metadata payment_intent_data[metadata] success_url cancel_url customer_email].freeze
  STRIPE_BUYER_CODES = %w[email_invalid url_invalid].freeze

  # Stripe refusing one buyer's values, or an order under the settlement currency's minimum, fails only that purchase,
  # so one checkout can't lock the event for everyone. Its other invalid requests (no such account, destination or tax
  # rate, an account that can't take charges) mean the organisation's setup is broken, so they lock it
  def self.stripe_invalid_request_error(error)
    return [:notify, false] if error.message&.include?('must add up to at least')

    param = error.param.to_s
    buyer_param = STRIPE_BUYER_PARAMS.any? { |p| param == p || param.start_with?("#{p}[") }
    buyer_param || STRIPE_BUYER_CODES.include?(error.code) ? [:notify, false] : :lock
  end

  # The advice purchase_error_for gives with a provider's errors that lock an event, for the locked alert, which has only the provider's name
  def self.dashboard_help_for(provider_name)
    all.find { |pm| pm.provider_name == provider_name }&.dashboard_help
  end

  def available?(event)
    return false if org_condition && !org_condition.call(event.organisation)

    event_condition.call(event)
  end

  def contribution_reminder?(org)
    condition = contribution_reminder_condition
    return false unless condition

    condition.call(org)
  end

  # A method's own contribution_reminder lambda, or else its org_condition, unless checkout can already collect
  # Dandelion donations through it (platform_donations) or it takes no payment (complimentary)
  def contribution_reminder_condition
    return contribution_reminder if contribution_reminder

    org_condition unless platform_donations || complimentary
  end

  def button_label(event)
    label.respond_to?(:call) ? label.call(event) : label
  end

  def process_payment(order:, event:, account: nil, cohost: nil, utm: {})
    process.call(order: order, event: event, account: account, cohost: cohost, utm: utm)
  end

  # The least an order for event in currency can come to and be paid this way, or nil for no minimum
  def minimum_amount(event, currency)
    @minimum_amount&.call(event, currency)
  end

  def order_currency_for(event)
    @order_currency&.call(event) || event.currency
  end

  def matches?(record)
    identity_fields.any? { |field| record.respond_to?(field) && record.public_send(field).present? }
  end

  def payment_id(record)
    return unless payment_id_field && record.respond_to?(payment_id_field)

    record.public_send(payment_id_field)
  end

  # Colours come from the badge-payment-<name> class in app.css
  def badge(record)
    return unless @badge

    text = badge_text.respond_to?(:call) ? badge_text.call(record) : badge_text
    text ||= provider_name
    return if text.blank?

    { class: "badge-payment-#{name.dasherize}", text: text }
  end
end

EventPaymentMethod.new('rsvp',
                       label: ->(event) { event.rsvp_button_text || I18n.t('lib.event_payment_method.rsvp') },
                       outline: false,
                       visible: true,
                       complimentary: true,
                       process: ->(**kwargs) { EventPaymentMethod::Rsvp.call(**kwargs) })

EventPaymentMethod.new('coinbase',
                       provider_name: 'Coinbase',
                       identity_fields: %i[coinbase_checkout_id],
                       org_condition: ->(_org) { false },
                       event_condition: ->(_event) { false })

EventPaymentMethod.new('stripe',
                       redirect: true,
                       label: ->(_event) { I18n.t('lib.event_payment_method.pay') },
                       badge: false,
                       outline: false,
                       card: true,
                       platform_donations: true,
                       contribution_reminder: ->(org) { org.stripe_client_id },
                       contribution_reminder_label: 'Stripe Connect',
                       provider_name: 'Stripe',
                       identity_fields: %i[session_id payment_intent],
                       payment_id_field: :payment_intent,
                       org_condition: ->(org) { org.stripe_connect_json || org.stripe_sk },
                       event_condition: ->(event) { FIAT_CURRENCIES.include?(event.currency) },
                       process: ->(**kwargs) { EventPaymentMethod::Stripe.call(**kwargs) },
                       refund: ->(record, **kwargs) { EventPaymentMethod::Stripe.refund(record, **kwargs) },
                       minimum_amount: ->(_event, currency) { EventPaymentMethod::STRIPE_MINIMUM_CHARGES[currency] },
                       # Quote refuses orders under the minimum, but an order converted to the account's settlement
                       # currency must meet that currency's minimum too
                       purchase_errors: {
                         Stripe::InvalidRequestError => ->(e) { EventPaymentMethod.stripe_invalid_request_error(e) },
                         # The account disconnected Dandelion in Stripe, or the organisation's own key lacks permissions
                         Stripe::PermissionError => :lock
                       })

EventPaymentMethod.new('mollie',
                       redirect: true,
                       label: ->(_event) { I18n.t('lib.event_payment_method.pay_with_mollie') },
                       provider_name: 'Mollie',
                       payment_id_field: :mollie_payment_id,
                       org_condition: ->(org) { org.mollie_api_key },
                       event_condition: ->(event) { FIAT_CURRENCIES.include?(event.currency) },
                       process: ->(**kwargs) { EventPaymentMethod::Mollie.call(**kwargs) },
                       refund: ->(record, **kwargs) { EventPaymentMethod::Mollie.refund(record, **kwargs) },
                       purchase_errors: {
                         Mollie::RequestError => lambda { |e|
                           [401, 403].include?(e.status.to_i) ? :lock : :notify
                         }
                       })

EventPaymentMethod.new('paypal',
                       redirect: true,
                       label: ->(_event) { I18n.t('lib.event_payment_method.pay_with_paypal') },
                       provider_name: 'PayPal',
                       identity_fields: %i[paypal_order_id paypal_capture_id],
                       payment_id_field: :paypal_capture_id,
                       org_condition: ->(org) { org.paypal_client_id && org.paypal_secret },
                       event_condition: ->(event) { FIAT_CURRENCIES.include?(event.currency) },
                       process: ->(**kwargs) { EventPaymentMethod::Paypal.call(**kwargs) },
                       refund: ->(record, **kwargs) { EventPaymentMethod::Paypal.refund(record, **kwargs) },
                       purchase_errors: {
                         Paypal::RequestError => lambda { |e|
                           [401, 403].include?(e.status.to_i) ? :lock : :notify
                         }
                       })

EventPaymentMethod.new('gocardless_instant',
                       redirect: true,
                       label: ->(_event) { I18n.t('lib.event_payment_method.pay_with_gocardless') },
                       provider_name: 'GoCardless',
                       contribution_reminder_label: 'GoCardless Instant Bank Pay',
                       identity_fields: %i[gocardless_payment_request_id gocardless_payment_id],
                       payment_id_field: :gocardless_payment_id,
                       org_condition: ->(org) { org.gocardless_instant_bank_pay && org.gocardless_access_token },
                       event_condition: ->(event) { GOCARDLESS_CURRENCIES.include?(event.currency) },
                       dashboard_help: -> { I18n.t('lib.event_payment_method.dashboard_help') },
                       process: ->(**kwargs) { EventPaymentMethod::GoCardlessInstantBankPay.call(**kwargs) },
                       refund: ->(record, **kwargs) { EventPaymentMethod::GoCardlessInstantBankPay.refund(record, **kwargs) },
                       minimum_amount: ->(_event, currency) { EventPaymentMethod::GOCARDLESS_MINIMUM_PAYMENTS[currency] },
                       purchase_errors: {
                         GoCardlessPro::InvalidApiUsageError => :lock,
                         GoCardlessPro::ValidationError => ->(e) { EventPaymentMethod.gocardless_validation_error(e) }
                       })

EventPaymentMethod.new('gocardless_instalment',
                       label: ->(event) { I18n.t('lib.event_payment_method.pay_in_instalments', n: event.gocardless_instalment_count) },
                       provider_name: 'GoCardless',
                       contribution_reminder_label: 'GoCardless instalments',
                       badge_text: 'GoCardless instalments',
                       identity_fields: %i[gocardless_billing_request_id],
                       org_condition: ->(org) { org.gocardless_instalments && org.gocardless_access_token },
                       event_condition: ->(event) {
                         event.gocardless_instalment_count.to_i >= 2 && GOCARDLESS_CURRENCIES.include?(event.currency)
                       },
                       dashboard_help: -> { I18n.t('lib.event_payment_method.dashboard_help') },
                       process: ->(**kwargs) { EventPaymentMethod::GoCardlessInstalment.call(**kwargs) },
                       # Each instalment is a payment of its own, taken once the schedule is set up after checkout
                       minimum_amount: lambda { |event, currency|
                         EventPaymentMethod::GOCARDLESS_MINIMUM_PAYMENTS[currency]&.*(event.gocardless_instalment_count.to_i)
                       },
                       purchase_errors: {
                         GoCardlessPro::InvalidApiUsageError => :lock,
                         GoCardlessPro::ValidationError => ->(e) { EventPaymentMethod.gocardless_validation_error(e) }
                       })

EventPaymentMethod.new('opencollective',
                       label: ->(_event) { I18n.t('lib.event_payment_method.pay_with_open_collective') },
                       provider_name: 'Open Collective',
                       badge_text: ->(record) { "OC: #{record.oc_secret.split('dandelion:').last}" },
                       identity_fields: %i[oc_secret],
                       org_condition: lambda(&:oc_slug),
                       event_condition: lambda(&:oc_slug),
                       partial: 'purchase/pay_with_opencollective',
                       process: ->(**kwargs) { EventPaymentMethod::OpenCollective.call(**kwargs) })

EventPaymentMethod.new('evm',
                       label: lambda { |event|
                         event.currency.in?(%w[BREAD USD]) ? I18n.t('lib.event_payment_method.pay_with_bread') : I18n.t('lib.event_payment_method.pay_with_chain', chain: event.chain&.name)
                       },
                       badge_text: ->(record) { "EVM: #{record.evm_secret}" },
                       identity_fields: %i[evm_secret],
                       org_condition: lambda(&:evm_address),
                       event_condition: lambda { |event|
                         event.chain && (EVM_CURRENCIES.include?(event.currency) || event.currency == 'USD')
                       },
                       order_currency: ->(event) { event.currency == 'USD' ? 'BREAD' : event.currency },
                       partial: 'purchase/pay_with_evm',
                       process: ->(**kwargs) { EventPaymentMethod::Evm.call(**kwargs) })
