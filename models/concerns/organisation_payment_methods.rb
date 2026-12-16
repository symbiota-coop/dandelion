module OrganisationPaymentMethods
  extend ActiveSupport::Concern

  included do
    # Stripe: Connect OAuth, API keys, Checkout, and platform contributions
    field :stripe_connect_json, type: String
    field :stripe_account_json, type: String
    field :stripe_client_id, type: String
    field :stripe_endpoint_secret, type: String
    field :stripe_pk, type: String
    field :stripe_sk, type: String
    field :stripe_customer_id, type: String
    field :card_last4, type: String
    field :billing_address_collection, type: Mongoid::Boolean
    field :tax_rate_id, type: String

    # Mollie
    field :mollie_api_key, type: String

    # PayPal
    field :paypal_client_id, type: String
    field :paypal_secret, type: String
    field :paypal_sandbox, type: Mongoid::Boolean

    # GoCardless: Instant Bank Pay, instalments, and monthly-donor subscriptions
    field :gocardless_access_token, type: String
    field :gocardless_endpoint_secret, type: String
    field :gocardless_filter, type: String
    field :gocardless_instant_bank_pay, type: Mongoid::Boolean
    field :gocardless_instalments, type: Mongoid::Boolean
    field :gocardless_subscriptions, type: Mongoid::Boolean
    field :gocardless_sync_error, type: String

    # Patreon: monthly donors, synced nightly with API v2
    field :patreon_client_id, type: String
    field :patreon_client_secret, type: String
    field :patreon_refresh_token, type: String
    field :patreon_sync_error, type: String

    # EVM (crypto)
    field :evm_address, type: String

    # Open Collective
    field :oc_slug, type: String

    validates_format_of :stripe_sk, with: /\A[a-z0-9_]+\z/i, allow_nil: true
    validates_format_of :stripe_pk, with: /\A[a-z0-9_]+\z/i, allow_nil: true

    before_validation do
      %w[mollie_api_key paypal_client_id paypal_secret gocardless_access_token gocardless_endpoint_secret patreon_client_id patreon_client_secret patreon_refresh_token evm_address oc_slug].each do |f|
        send("#{f}=", send(f).strip) if send(f)
      end

      errors.add(:tax_rate_id, I18n.t('models.organisation_payment_methods.errors.tax_rate_id_must_start_with_txr')) if tax_rate_id && !tax_rate_id.starts_with?('txr_')

      if Padrino.env == :production && account && !account.admin?
        errors.add(:stripe_sk, I18n.t('models.organisation_payment_methods.errors.stripe_sk_must_start_with_sk_live')) if stripe_sk && !stripe_sk.starts_with?('sk_live_')
        errors.add(:stripe_pk, I18n.t('models.organisation_payment_methods.errors.stripe_pk_must_start_with_pk_live')) if stripe_pk && !stripe_pk.starts_with?('pk_live_')
      end
      errors.add(:stripe_sk, I18n.t('models.organisation_payment_methods.errors.stripe_sk_must_be_present_if_stripe_public')) if stripe_pk && !stripe_sk

      if mollie_api_key.present? && !mollie_api_key.match?(/\A(live|test)_[A-Za-z0-9]+\z/)
        errors.add(:mollie_api_key, I18n.t('models.organisation_payment_methods.errors.mollie_api_key_must_start_with_live_or_test'))
      end
      if Padrino.env == :production && account && !account.admin? && mollie_api_key && !mollie_api_key.starts_with?('live_')
        errors.add(:mollie_api_key, I18n.t('models.organisation_payment_methods.errors.mollie_api_key_must_start_with_live'))
      end

      errors.add(:paypal_secret, I18n.t('models.organisation_payment_methods.errors.paypal_secret_must_be_present_if_paypal_client')) if paypal_client_id && !paypal_secret
      errors.add(:paypal_client_id, I18n.t('models.organisation_payment_methods.errors.paypal_client_id_must_be_present_if_paypal_secret')) if paypal_secret && !paypal_client_id
      if Padrino.env == :production && account && !account.admin? && paypal_sandbox
        errors.add(:paypal_sandbox, I18n.t('models.organisation_payment_methods.errors.paypal_sandbox_cannot_be_used_in_production'))
      end

      errors.add(:gocardless_instant_bank_pay, I18n.t('models.organisation_payment_methods.errors.gocardless_instant_bank_pay_requires_gocardless_webhook_secret')) if gocardless_instant_bank_pay && !gocardless_endpoint_secret
      errors.add(:gocardless_instalments, I18n.t('models.organisation_payment_methods.errors.gocardless_instalments_requires_gocardless_webhook_secret')) if gocardless_instalments && !gocardless_endpoint_secret

      patreon_fields = %i[patreon_client_id patreon_client_secret patreon_refresh_token]
      if patreon_fields.any? { |f| send(f) }
        patreon_fields.each { |f| errors.add(f, I18n.t('models.organisation_payment_methods.errors.f_must_be_provided_if_other_patreon')) unless send(f) }
      end
      self.patreon_sync_error = nil if patreon_refresh_token_changed?
      self.gocardless_sync_error = nil if gocardless_access_token_changed?
    end
  end

  class_methods do
    def payment_human_attribute_names
      {
        stripe_client_id: I18n.t('models.organisation_payment_methods.attribute_names.stripe_client_id'),
        stripe_endpoint_secret: I18n.t('models.organisation_payment_methods.attribute_names.stripe_endpoint_secret'),
        stripe_pk: I18n.t('models.organisation_payment_methods.attribute_names.stripe_pk'),
        stripe_sk: I18n.t('models.organisation_payment_methods.attribute_names.stripe_sk'),
        mollie_api_key: I18n.t('models.organisation_payment_methods.attribute_names.mollie_api_key'),
        paypal_client_id: I18n.t('models.organisation_payment_methods.attribute_names.paypal_client_id'),
        paypal_secret: I18n.t('models.organisation_payment_methods.attribute_names.paypal_secret'),
        paypal_sandbox: I18n.t('models.organisation_payment_methods.attribute_names.paypal_sandbox'),
        gocardless_access_token: I18n.t('models.organisation_payment_methods.attribute_names.gocardless_access_token'),
        gocardless_endpoint_secret: I18n.t('models.organisation_payment_methods.attribute_names.gocardless_endpoint_secret'),
        gocardless_instant_bank_pay: I18n.t('models.organisation_payment_methods.attribute_names.gocardless_instant_bank_pay'),
        gocardless_instalments: I18n.t('models.organisation_payment_methods.attribute_names.gocardless_instalments'),
        gocardless_subscriptions: I18n.t('models.organisation_payment_methods.attribute_names.gocardless_subscriptions'),
        patreon_client_id: I18n.t('models.organisation_payment_methods.attribute_names.patreon_client_id'),
        patreon_client_secret: I18n.t('models.organisation_payment_methods.attribute_names.patreon_client_secret'),
        patreon_refresh_token: I18n.t('models.organisation_payment_methods.attribute_names.patreon_refresh_token'),
        evm_address: I18n.t('models.organisation_payment_methods.attribute_names.evm_address'),
        oc_slug: I18n.t('models.organisation_payment_methods.attribute_names.oc_slug'),
        tax_rate_id: I18n.t('models.organisation_payment_methods.attribute_names.tax_rate_id')
      }
    end

    def payment_hints
      {
        stripe_pk: I18n.t('models.organisation_payment_methods.hints.stripe_pk'),
        stripe_sk: I18n.t('models.organisation_payment_methods.hints.stripe_sk'),
        stripe_endpoint_secret: I18n.t('models.organisation_payment_methods.hints.stripe_endpoint_secret'),
        stripe_client_id: I18n.t('models.organisation_payment_methods.hints.stripe_client_id'),
        mollie_api_key: I18n.t('models.organisation_payment_methods.hints.mollie_api_key'),
        paypal_client_id: I18n.t('models.organisation_payment_methods.hints.paypal_client_id'),
        paypal_secret: I18n.t('models.organisation_payment_methods.hints.paypal_secret'),
        paypal_sandbox: I18n.t('models.organisation_payment_methods.hints.paypal_sandbox'),
        gocardless_instant_bank_pay: I18n.t('models.organisation_payment_methods.hints.gocardless_instant_bank_pay'),
        gocardless_instalments: I18n.t('models.organisation_payment_methods.hints.gocardless_instalments'),
        patreon_refresh_token: I18n.t('models.organisation_payment_methods.hints.patreon_refresh_token'),
        evm_address: I18n.t('models.organisation_payment_methods.hints.evm_address'),
        oc_slug: I18n.t('models.organisation_payment_methods.hints.oc_slug'),
        tax_rate_id: I18n.t('models.organisation_payment_methods.hints.tax_rate_id')
      }
    end
  end
end
