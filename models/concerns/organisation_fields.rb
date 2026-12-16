module OrganisationFields
  extend ActiveSupport::Concern

  include EmailFields

  included do
    field :name, type: String
    field :slug, type: String
    field :website, type: String
    field :reply_to, type: String
    field :intro_text, type: String
    field :image_uid, type: String
    field :image_width_unmagic, type: Integer
    field :image_height_unmagic, type: Integer
    field :has_image, type: Mongoid::Boolean
    field :plausible_analytics_domain, type: String
    field :simple_analytics_domain, type: String
    field :mailgun_api_key, type: String
    field :mailgun_domain, type: String
    field :mailgun_region, type: String
    field :mailgun_webhook_signing_key, type: String
    field :mailgun_sto, type: Mongoid::Boolean
    field :calendar_import_urls, type: String
    field :calendar_import_last_synced_at, type: Time
    field :calendar_import_last_sync_error, type: String
    field :calendar_import_feed_calendar_names, type: Hash, default: {}
    field :location, type: String
    field :coordinates, type: Array
    field :collect_location, type: Mongoid::Boolean
    field :collect_phone, type: Mongoid::Boolean
    field :post_url, type: String
    field :extra_info_for_ticket_email, type: String
    field :event_footer, type: String
    field :minimal_head, type: String
    field :theme_color, type: String
    field :theme_background_color, type: String
    field :near_select_suffix, type: String
    field :followers_count, type: Integer
    field :subscribed_accounts_count, type: Integer
    field :monthly_donors_count, type: Integer
    field :monthly_donations_count, type: String
    field :currency, type: String
    field :affiliate_credit_percentage, type: Integer
    field :welcome_from, type: String
    field :welcome_subject, type: String
    field :welcome_body, type: String
    field :monthly_donation_welcome_from, type: String
    field :monthly_donation_welcome_subject, type: String
    field :monthly_donation_welcome_body, type: String
    field :add_a_donation_to, type: String
    field :donation_text, type: String
    field :become_a_member_url, type: String
    field :events_banner, type: String
    field :banned_emails, type: String
    field :paid_up, type: Mongoid::Boolean
    field :paid_up_fraction, type: Float
    field :send_ticket_emails_from_organisation, type: Mongoid::Boolean
    field :show_sign_in_link_in_ticket_emails, type: Mongoid::Boolean
    field :show_ticketholder_link_in_ticket_emails, type: Mongoid::Boolean
    field :experimental, type: Mongoid::Boolean
    field :unsanitized_ok, type: Mongoid::Boolean
    field :can_set_contribution, type: Mongoid::Boolean
    field :contribution_not_required, type: Mongoid::Boolean
    field :contribution_requested_gbp_cache, type: Float
    field :contribution_paid_gbp_cache, type: Float
    field :ical_full, type: Mongoid::Boolean
    field :allow_purchase_url, type: Mongoid::Boolean
    field :change_select_tickets_title, type: Mongoid::Boolean
    field :event_image_required_height, type: Integer
    field :event_image_required_width, type: Integer
    field :restrict_cohosting, type: Mongoid::Boolean
    field :psychedelic, type: Mongoid::Boolean
    field :hide_few_left, type: Mongoid::Boolean
    field :terms_and_conditions_url, type: String
    field :terms_and_conditions, type: String
    field :terms_and_conditions_check_box, type: Mongoid::Boolean
    field :require_organiser_or_revenue_sharer, type: Mongoid::Boolean
    field :hide_ticket_revenue, type: Mongoid::Boolean
    field :allow_iframes, type: Mongoid::Boolean
    field :time_zone, type: String
    field :fixed_contribution_gbp, type: Float
    field :feedback_summary, type: String
    field :feedback_summary_last_refreshed_at, type: Time
    field :feedback_summary_requested_at, type: Time
    field :feedback_summary_failed_at, type: Time
    field :use_event_slugs_in_order_descriptions, type: Mongoid::Boolean
    field :percent_requested, type: Float
    field :event_types, type: String
    field :start_date_placeholder, type: String
    field :end_date_placeholder, type: String
    field :event_types_placeholder, type: String
    field :show_details_table_in_ticket_emails, type: Mongoid::Boolean
    field :hide_from_homepage, type: Mongoid::Boolean
    field :event_questions_to_include_in_metadata, type: Array
    field :atproto_handle, type: String
    field :atproto_app_password, type: String
    field :atproto_did, type: String
    field :no_referrer, type: Mongoid::Boolean
    field :referred_at, type: Time
    field :allow_event_submissions, type: Mongoid::Boolean
    field :disable_new_account_form, type: Mongoid::Boolean
  end

  class_methods do
    def human_attribute_name(attr, options = {})
      names = (@human_attribute_names ||= {})[I18n.locale] ||= {
        name: I18n.t('models.organisation_fields.attribute_names.name'),
        slug: I18n.t('models.organisation_fields.attribute_names.slug'),
        intro_text: I18n.t('models.organisation_fields.attribute_names.intro_text'),
        extra_info_for_ticket_email: I18n.t('models.organisation_fields.attribute_names.extra_info_for_ticket_email'),
        plausible_analytics_domain: I18n.t('models.organisation_fields.attribute_names.plausible_analytics_domain'),
        simple_analytics_domain: I18n.t('models.organisation_fields.attribute_names.simple_analytics_domain'),
        mailgun_api_key: I18n.t('models.organisation_fields.attribute_names.mailgun_api_key'),
        mailgun_webhook_signing_key: I18n.t('models.organisation_fields.attribute_names.mailgun_webhook_signing_key'),
        calendar_import_urls: I18n.t('models.organisation_fields.attribute_names.calendar_import_urls'),
        collect_location: I18n.t('models.organisation_fields.attribute_names.collect_location'),
        collect_phone: I18n.t('models.organisation_fields.attribute_names.collect_phone'),
        reply_to: I18n.t('models.organisation_fields.attribute_names.reply_to'),
        minimal_head: I18n.t('models.organisation_fields.attribute_names.minimal_head'),
        theme_color: I18n.t('models.organisation_fields.attribute_names.theme_color'),
        welcome_from: I18n.t('models.organisation_fields.attribute_names.welcome_from'),
        welcome_subject: I18n.t('models.organisation_fields.attribute_names.welcome_subject'),
        welcome_body: I18n.t('models.organisation_fields.attribute_names.welcome_body'),
        monthly_donation_welcome_from: I18n.t('models.organisation_fields.attribute_names.monthly_donation_welcome_from'),
        monthly_donation_welcome_subject: I18n.t('models.organisation_fields.attribute_names.monthly_donation_welcome_subject'),
        monthly_donation_welcome_body: I18n.t('models.organisation_fields.attribute_names.monthly_donation_welcome_body'),
        become_a_member_url: I18n.t('models.organisation_fields.attribute_names.become_a_member_url'),
        terms_and_conditions_url: I18n.t('models.organisation_fields.attribute_names.terms_and_conditions_url'),
        add_a_donation_to: I18n.t('models.organisation_fields.attribute_names.add_a_donation_to'),
        donation_text: I18n.t('models.organisation_fields.attribute_names.donation_text'),
        show_details_table_in_ticket_emails: I18n.t('models.organisation_fields.attribute_names.show_details_table_in_ticket_emails'),
        show_ticketholder_link_in_ticket_emails: I18n.t('models.organisation_fields.attribute_names.show_ticketholder_link_in_ticket_emails'),
        event_image_required_width: I18n.t('models.organisation_fields.attribute_names.event_image_required_width'),
        event_image_required_height: I18n.t('models.organisation_fields.attribute_names.event_image_required_height'),
        restrict_cohosting: I18n.t('models.organisation_fields.attribute_names.restrict_cohosting'),
        atproto_handle: I18n.t('models.organisation_fields.attribute_names.atproto_handle'),
        atproto_app_password: I18n.t('models.organisation_fields.attribute_names.atproto_app_password'),
        affiliate_credit_percentage: I18n.t('models.organisation_fields.attribute_names.affiliate_credit_percentage'),
        allow_event_submissions: I18n.t('models.organisation_fields.attribute_names.allow_event_submissions')
      }.merge(email_human_attribute_names).merge(payment_human_attribute_names).merge(analytics_human_attribute_names)
      names[attr.to_sym] || super
    end

    def new_hints
      (@new_hints ||= {})[I18n.locale] ||= {
        slug: I18n.t('models.organisation_fields.hints.slug'),
        image: I18n.t('models.organisation_fields.hints.image'),
        mailgun_api_key: I18n.t('models.organisation_fields.hints.mailgun_api_key'),
        mailgun_domain: I18n.t('models.organisation_fields.hints.mailgun_domain'),
        mailgun_webhook_signing_key: I18n.t('models.organisation_fields.hints.mailgun_webhook_signing_key'),
        calendar_import_urls: I18n.t('models.organisation_fields.hints.calendar_import_urls'),
        affiliate_credit_percentage: I18n.t('models.organisation_fields.hints.affiliate_credit_percentage'),
        add_a_donation_to: I18n.t('models.organisation_fields.hints.add_a_donation_to'),
        donation_text: I18n.t('models.organisation_fields.hints.donation_text'),
        become_a_member_url: I18n.t('models.organisation_fields.hints.become_a_member_url'),
        terms_and_conditions_url: I18n.t('models.organisation_fields.hints.terms_and_conditions_url'),
        terms_and_conditions: I18n.t('models.organisation_fields.hints.terms_and_conditions'),
        terms_and_conditions_check_box: I18n.t('models.organisation_fields.hints.terms_and_conditions_check_box'),
        event_footer: I18n.t('models.organisation_fields.hints.event_footer'),
        banned_emails: I18n.t('models.organisation_fields.hints.banned_emails'),
        event_image_required_width: I18n.t('models.organisation_fields.hints.event_image_required_width'),
        event_image_required_height: I18n.t('models.organisation_fields.hints.event_image_required_height'),
        restrict_cohosting: I18n.t('models.organisation_fields.hints.restrict_cohosting'),
        hide_ticket_revenue: I18n.t('models.organisation_fields.hints.hide_ticket_revenue'),
        collect_location: I18n.t('models.organisation_fields.hints.collect_location'),
        collect_phone: I18n.t('models.organisation_fields.hints.collect_phone'),
        referrer_id: I18n.t('models.organisation_fields.hints.referrer_id'),
        minimal_head: I18n.t('models.organisation_fields.hints.minimal_head'),
        allow_event_submissions: I18n.t('models.organisation_fields.hints.allow_event_submissions')
      }.merge(email_hints).merge(payment_hints).merge(analytics_hints)
    end

    def edit_hints
      {}.merge(new_hints)
    end

    def mailgun_regions
      ['', 'EU', 'US']
    end
  end
end
