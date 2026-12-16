module GatheringFields
  extend ActiveSupport::Concern

  included do
    field :name, type: String
    field :slug, type: String
    field :location, type: String
    field :coordinates, type: Array
    field :image_uid, type: String
    field :image_width_unmagic, type: Integer
    field :image_height_unmagic, type: Integer
    field :has_image, type: Mongoid::Boolean
    field :intro_for_members, type: String
    field :welcome_email, type: String
    field :privacy, type: String
    field :intro_for_non_members, type: String
    field :application_questions, type: String
    field :joining_questions, type: String
    field :fixed_threshold, type: Integer
    field :member_limit, type: Integer
    field :proposing_delay, type: Integer
    field :processed_via_dandelion, type: Integer, default: 0
    field :balance, type: Float, default: 0
    field :paypal_email, type: String
    field :currency, type: String
    field :invitations_granted, type: Integer
    field :stripe_endpoint_secret, type: String
    field :stripe_pk, type: String
    field :stripe_sk, type: String
    field :evm_address, type: String
    field :redirect_on_acceptance, type: String
    field :redirect_home, type: String
    field :choose_and_pay_label, type: String
    field :membership_count, type: Integer

    enablable.each do |x|
      field :"enable_#{x}", type: Mongoid::Boolean
    end

    %w[enable_supporters clear_up_optionships anonymise_supporters democratic_threshold require_reason_proposer require_reason_supporter hide_members_on_application_form hide_invitations listed hide_paid].each do |b|
      field b.to_sym, type: Mongoid::Boolean
    end
  end

  class_methods do
    def privacies
      { I18n.t('models.gathering_fields.privacy_open') => 'open', I18n.t('models.gathering_fields.privacy_closed') => 'closed', I18n.t('models.gathering_fields.privacy_secret') => 'secret' }
    end

    def enablable
      %w[contributions teams timetables rotas shift_worth inventory budget partial_payments]
    end

    def human_attribute_name(attr, options = {})
      {
        slug: I18n.t('models.gathering_fields.attribute_names.slug'),
        intro_for_non_members: I18n.t('models.gathering_fields.attribute_names.intro_for_non_members'),
        paypal_email: I18n.t('models.gathering_fields.attribute_names.paypal_email'),
        fixed_threshold: I18n.t('models.gathering_fields.attribute_names.fixed_threshold'),
        democratic_threshold: I18n.t('models.gathering_fields.attribute_names.democratic_threshold'),
        require_reason_proposer: I18n.t('models.gathering_fields.attribute_names.require_reason_proposer'),
        require_reason_supporter: I18n.t('models.gathering_fields.attribute_names.require_reason_supporter'),
        hide_members_on_application_form: I18n.t('models.gathering_fields.attribute_names.hide_members_on_application_form'),
        invitations_granted: I18n.t('models.gathering_fields.attribute_names.invitations_granted'),
        hide_invitations: I18n.t('models.gathering_fields.attribute_names.hide_invitations'),
        clear_up_optionships: I18n.t('models.gathering_fields.attribute_names.clear_up_optionships'),
        enable_contributions: I18n.t('models.gathering_fields.attribute_names.enable_contributions'),
        stripe_endpoint_secret: I18n.t('models.gathering_fields.attribute_names.stripe_endpoint_secret'),
        stripe_pk: I18n.t('models.gathering_fields.attribute_names.stripe_pk'),
        stripe_sk: I18n.t('models.gathering_fields.attribute_names.stripe_sk'),
        evm_address: I18n.t('models.gathering_fields.attribute_names.evm_address'),
        privacy: I18n.t('models.gathering_fields.attribute_names.privacy'),
        listed: I18n.t('models.gathering_fields.attribute_names.listed'),
        enable_rotas: I18n.t('models.gathering_fields.attribute_names.enable_rotas'),
        hide_paid: I18n.t('models.gathering_fields.attribute_names.hide_paid')
      }[attr.to_sym] || super
    end

    def new_hints
      {
        slug: I18n.t('models.gathering_fields.hints.slug'),
        application_questions: I18n.t('models.gathering_fields.hints.application_questions'),
        joining_questions: I18n.t('models.gathering_fields.hints.joining_questions'),
        currency: I18n.t('models.gathering_fields.hints.currency'),
        fixed_threshold: I18n.t('models.gathering_fields.hints.fixed_threshold'),
        proposing_delay: I18n.t('models.gathering_fields.hints.proposing_delay'),
        stripe_pk: I18n.t('models.gathering_fields.hints.stripe_pk'),
        stripe_sk: I18n.t('models.gathering_fields.hints.stripe_sk'),
        stripe_endpoint_secret: I18n.t('models.gathering_fields.hints.stripe_endpoint_secret'),
        redirect_on_acceptance: I18n.t('models.gathering_fields.hints.redirect_on_acceptance'),
        enable_teams: I18n.t('models.gathering_fields.hints.enable_teams'),
        enable_timetables: I18n.t('models.gathering_fields.hints.enable_timetables'),
        enable_rotas: I18n.t('models.gathering_fields.hints.enable_rotas'),
        enable_contributions: I18n.t('models.gathering_fields.hints.enable_contributions'),
        enable_inventory: I18n.t('models.gathering_fields.hints.enable_inventory'),
        enable_budget: I18n.t('models.gathering_fields.hints.enable_budget'),
        enable_partial_payments: I18n.t('models.gathering_fields.hints.enable_partial_payments'),
        enable_shift_worth: I18n.t('models.gathering_fields.hints.enable_shift_worth'),
        clear_up_optionships: I18n.t('models.gathering_fields.hints.clear_up_optionships'),
        hide_paid: I18n.t('models.gathering_fields.hints.hide_paid')
      }
    end

    def edit_hints
      {}.merge(new_hints)
    end
  end
end
