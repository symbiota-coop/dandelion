module EventFields
  extend ActiveSupport::Concern

  include EmailFields

  included do
    attr_accessor :prevent_notifications, :duplicate, :update_activity_events, :prevent_order_refunds
    # Set by code that already knows the event's coordinates (iCal GEO), so a new location doesn't look them up again
    attr_accessor :coordinates_known
    # Set by code that already knows the time zone of those coordinates (a duplicate), so it isn't looked up again either
    attr_accessor :time_zone_known

    field :name, type: String
    field :slug, type: String
    field :start_time, type: Time
    field :end_time, type: Time
    field :location, type: String
    field :coordinates, type: Array
    field :image_uid, type: String
    field :image_width_unmagic, type: Integer
    field :image_height_unmagic, type: Integer
    field :has_image, type: Mongoid::Boolean
    field :description, type: String
    field :email, type: String
    field :facebook_event_url, type: String
    field :feedback_questions, type: String
    field :sent_feedback_requests_at, type: Time
    field :sent_reminders_at, type: Time
    field :sent_star_reminders_at, type: Time
    field :suggested_donation, type: Float
    field :minimum_donation, type: Float
    field :capacity, type: Integer
    field :extra_info_for_ticket_email, type: String
    field :extra_info_for_recording_email, type: String
    field :notes, type: String
    # Set when the event is cancelled rather than deleted: its page stays up after the soft delete, saying so, with the
    # admin's message if they left one
    field :cancelled, type: Mongoid::Boolean
    field :cancellation_message, type: String
    field :redirect_url, type: String
    field :purchase_url, type: String
    field :currency, type: String
    field :time_zone, type: String
    field :questions, type: String
    field :add_a_donation_to, type: String
    field :donation_text, type: String
    field :carousel_text, type: String
    field :select_tickets_intro, type: String
    field :select_tickets_outro, type: String
    field :select_tickets_title, type: String
    field :rsvp_button_text, type: String
    field :thank_you_text, type: String
    field :fixed_contribution_gbp, type: Float
    field :cap_gbp, type: Float
    field :promotion_fee_gbp, type: Float
    field :oc_slug, type: String
    field :tax_rate_id, type: String
    field :gocardless_instalment_count, type: Integer
    field :match_phrase, type: String
    field :cohosts_ids_cache, type: Array
    # The organisation and the cohosts, so Organisation#events_including_cohosted can match one field rather than an $or
    field :hosts_ids_cache, type: Array
    field :carousel_ids, type: Array
    field :theme_color, type: String
    field :voyage_embedding, type: Array
    field :atproto_uri, type: String
    field :calendar_import_feed_url, type: String
    field :calendar_import_uid, type: String
    field :calendar_import_source_url, type: String
    field :calendar_import_last_synced_at, type: Time
    field :reminder_hours_before, type: Integer
    field :feedback_hours_after, type: Integer
    field :terms_and_conditions_url, type: String
    field :terms_and_conditions, type: String
    field :locked_error, type: String
    field :locked_error_provider, type: String
    # Views of the event page, counted until the event starts (Event#count_page_view)
    field :page_views_count, type: Integer, default: 0

    field :revenue_share_to_revenue_sharer, type: Integer
    field :profit_share_to_organiser, type: Integer
    field :profit_share_to_coordinator, type: Integer
    field :profit_share_to_category_steward, type: Integer
    field :profit_share_to_social_media, type: Integer
    field :stripe_revenue_adjustment, type: Float

    %w[no_discounts hide_deleted_filters hide_discussion monthly_donors_only locked secret show_emails featured opt_in_organisation opt_in_facilitator hide_few_left hide_organisation_footer ask_hear_about send_order_notifications raw_description trending hide_from_carousels no_tickets_pdf send_ticketholder_confirmation enable_resales donations_to_organisation browsable hide_unavailable_tickets hidden_from_homepage blank_price_for_free_tickets ai_tagged sold_out_cache sold_out_due_to_sales_end_cache has_organisation minimal_only direct_charges no_sales_after_end_time always_show_full_ticket_form show_after_start_time has_recording hide_waitlist allow_ticket_type_waitlists evergreen terms_and_conditions_check_box].each do |b|
      field b.to_sym, type: Mongoid::Boolean
    end

    # Unused; kept so stale event-edit forms don't raise UnknownAttribute. Remove later.
    field :refund_deleted_orders, type: Mongoid::Boolean
  end

  def currency_or_default
    FIAT_CURRENCIES.include?(currency) ? currency : ENV['DEFAULT_CURRENCY']
  end

  def event_terms_and_conditions_override?
    terms_and_conditions.present? || terms_and_conditions_url.present?
  end

  def terms_and_conditions_for_purchase
    if event_terms_and_conditions_override?
      terms_and_conditions if terms_and_conditions.present?
    else
      organisation&.terms_and_conditions
    end
  end

  def terms_and_conditions_url_for_purchase
    if event_terms_and_conditions_override?
      terms_and_conditions_url if terms_and_conditions_url.present?
    else
      organisation&.terms_and_conditions_url
    end
  end

  def terms_acceptance_required?
    terms_and_conditions_check_box_for_purchase && (terms_and_conditions_for_purchase || terms_and_conditions_url_for_purchase).present?
  end

  def terms_and_conditions_check_box_for_purchase
    if event_terms_and_conditions_override?
      terms_and_conditions_check_box
    else
      organisation&.terms_and_conditions_check_box
    end
  end

  class_methods do
    # Hints with values from code (CoreExtensions.field_hint); the rest are in app/locale's hints.event
    def computed_hint(field)
      case field.to_sym
      when :feedback_hours_after
        I18n.t('models.event_fields.hints.feedback_hours_after', max: Event::MAX_FEEDBACK_HOURS_AFTER)
      when :update_activity_events
        fields = (Event::COPY_FIELDS - %w[last_saved_by]).map { |f| Event.human_attribute_name(f).downcase }
        I18n.t('models.event_fields.hints.update_activity_events', fields: fields.to_sentence(last_word_connector: I18n.t('models.event_fields.and_connector')))
      end
    end
  end
end
