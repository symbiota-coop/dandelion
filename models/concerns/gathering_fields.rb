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
  end
end
