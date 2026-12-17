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
    def mailgun_regions
      ['', 'EU', 'US']
    end
  end
end
