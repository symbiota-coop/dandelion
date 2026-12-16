module EventFields
  extend ActiveSupport::Concern

  include EmailFields

  included do
    attr_accessor :prevent_notifications, :duplicate, :update_activity_events, :prevent_order_refunds
    # Set by code that already knows the event's coordinates (iCal GEO), so a new location doesn't look them up again
    attr_accessor :coordinates_known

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
      organisation.try(:terms_and_conditions)
    end
  end

  def terms_and_conditions_url_for_purchase
    if event_terms_and_conditions_override?
      terms_and_conditions_url if terms_and_conditions_url.present?
    else
      organisation.try(:terms_and_conditions_url)
    end
  end

  def terms_acceptance_required?
    terms_and_conditions_check_box_for_purchase && (terms_and_conditions_for_purchase || terms_and_conditions_url_for_purchase).present?
  end

  def terms_and_conditions_check_box_for_purchase
    if event_terms_and_conditions_override?
      terms_and_conditions_check_box
    else
      organisation.try(:terms_and_conditions_check_box)
    end
  end

  class_methods do
    def human_attribute_name(attr, options = {})
      names = (@human_attribute_names ||= {})[I18n.locale] ||= {
        description: I18n.t('models.event_fields.attribute_names.description'),
        name: I18n.t('models.event_fields.attribute_names.name'),
        slug: I18n.t('models.event_fields.attribute_names.slug'),
        email: I18n.t('models.event_fields.attribute_names.email'),
        questions: I18n.t('models.event_fields.attribute_names.questions'),
        facebook_event_url: I18n.t('models.event_fields.attribute_names.facebook_event_url'),
        show_emails: I18n.t('models.event_fields.attribute_names.show_emails'),
        opt_in_organisation: I18n.t('models.event_fields.attribute_names.opt_in_organisation'),
        opt_in_facilitator: I18n.t('models.event_fields.attribute_names.opt_in_facilitator'),
        redirect_url: I18n.t('models.event_fields.attribute_names.redirect_url'),
        add_a_donation_to: I18n.t('models.event_fields.attribute_names.add_a_donation_to'),
        donation_text: I18n.t('models.event_fields.attribute_names.donation_text'),
        start_time: I18n.t('models.event_fields.attribute_names.start_time'),
        end_time: I18n.t('models.event_fields.attribute_names.end_time'),
        extra_info_for_ticket_email: I18n.t('models.event_fields.attribute_names.extra_info_for_ticket_email'),
        extra_info_for_recording_email: I18n.t('models.event_fields.attribute_names.extra_info_for_recording_email'),
        purchase_url: I18n.t('models.event_fields.attribute_names.purchase_url'),
        no_discounts: I18n.t('models.event_fields.attribute_names.no_discounts'),
        notes: I18n.t('models.event_fields.attribute_names.notes'),
        ask_hear_about: I18n.t('models.event_fields.attribute_names.ask_hear_about'),
        capacity: I18n.t('models.event_fields.attribute_names.capacity'),
        gathering_id: I18n.t('models.event_fields.attribute_names.gathering_id'),
        send_order_notifications: I18n.t('models.event_fields.attribute_names.send_order_notifications'),
        reminder_hours_before: I18n.t('models.event_fields.attribute_names.reminder_hours_before'),
        feedback_hours_after: I18n.t('models.event_fields.attribute_names.feedback_hours_after'),
        oc_slug: I18n.t('models.event_fields.attribute_names.oc_slug'),
        no_tickets_pdf: I18n.t('models.event_fields.attribute_names.no_tickets_pdf'),
        send_ticketholder_confirmation: I18n.t('models.event_fields.attribute_names.send_ticketholder_confirmation'),
        hide_few_left: I18n.t('models.event_fields.attribute_names.hide_few_left'),
        rsvp_button_text: I18n.t('models.event_fields.attribute_names.rsvp_button_text'),
        thank_you_text: I18n.t('models.event_fields.attribute_names.thank_you_text'),
        tax_rate_id: I18n.t('models.event_fields.attribute_names.tax_rate_id'),
        gocardless_instalment_count: I18n.t('models.event_fields.attribute_names.gocardless_instalment_count'),
        carousel_text: I18n.t('models.event_fields.attribute_names.carousel_text'),
        page_image: I18n.t('models.event_fields.attribute_names.page_image'),
        match_phrase: I18n.t('models.event_fields.attribute_names.match_phrase'),
        minimal_only: I18n.t('models.event_fields.attribute_names.minimal_only'),
        theme_color: I18n.t('models.event_fields.attribute_names.theme_color'),
        hide_waitlist: I18n.t('models.event_fields.attribute_names.hide_waitlist'),
        allow_ticket_type_waitlists: I18n.t('models.event_fields.attribute_names.allow_ticket_type_waitlists'),
        no_sales_after_end_time: I18n.t('models.event_fields.attribute_names.no_sales_after_end_time'),
        show_after_start_time: I18n.t('models.event_fields.attribute_names.show_after_start_time'),
        evergreen: I18n.t('models.event_fields.attribute_names.evergreen'),
        update_activity_events: I18n.t('models.event_fields.attribute_names.update_activity_events'),
        terms_and_conditions_url: I18n.t('models.event_fields.attribute_names.terms_and_conditions_url'),
        terms_and_conditions: I18n.t('models.event_fields.attribute_names.terms_and_conditions')
      }.merge(email_human_attribute_names).merge({
                                                   recording_email_title: I18n.t('models.event_fields.attribute_names.recording_email_title'),
                                                   recording_email_greeting: I18n.t('models.event_fields.attribute_names.recording_email_greeting')
                                                 }).merge(analytics_human_attribute_names)
      names[attr.to_sym] || super
    end

    def new_hints
      (@new_hints ||= {})[I18n.locale] ||= {
        slug: I18n.t('models.event_fields.hints.slug'),
        image: I18n.t('models.event_fields.hints.image'),
        start_time: I18n.t('models.event_fields.hints.start_time'),
        end_time: I18n.t('models.event_fields.hints.end_time'),
        add_a_donation_to: I18n.t('models.event_fields.hints.add_a_donation_to'),
        location: I18n.t('models.event_fields.hints.location'),
        oc_slug: I18n.t('models.event_fields.hints.oc_slug'),
        donation_text: I18n.t('models.event_fields.hints.donation_text'),
        carousel_text: I18n.t('models.event_fields.hints.carousel_text'),
        page_image: I18n.t('models.event_fields.hints.page_image'),
        select_tickets_title: I18n.t('models.event_fields.hints.select_tickets_title'),
        select_tickets_intro: I18n.t('models.event_fields.hints.select_tickets_intro'),
        select_tickets_outro: I18n.t('models.event_fields.hints.select_tickets_outro'),
        rsvp_button_text: I18n.t('models.event_fields.hints.rsvp_button_text'),
        thank_you_text: I18n.t('models.event_fields.hints.thank_you_text'),
        ask_hear_about: I18n.t('models.event_fields.hints.ask_hear_about'),
        suggested_donation: I18n.t('models.event_fields.hints.suggested_donation'),
        extra_info_for_ticket_email: I18n.t('models.event_fields.hints.extra_info_for_ticket_email'),
        extra_info_for_recording_email: I18n.t('models.event_fields.hints.extra_info_for_recording_email'),
        featured: I18n.t('models.event_fields.hints.featured'),
        secret: I18n.t('models.event_fields.hints.secret'),
        locked: I18n.t('models.event_fields.hints.locked'),
        hide_discussion: I18n.t('models.event_fields.hints.hide_discussion'),
        hide_from_carousels: I18n.t('models.event_fields.hints.hide_from_carousels'),
        show_emails: I18n.t('models.event_fields.hints.show_emails'),
        opt_in_organisation: I18n.t('models.event_fields.hints.opt_in_organisation'),
        opt_in_facilitator: I18n.t('models.event_fields.hints.opt_in_facilitator'),
        monthly_donors_only: I18n.t('models.event_fields.hints.monthly_donors_only'),
        no_discounts: I18n.t('models.event_fields.hints.no_discounts'),
        redirect_url: I18n.t('models.event_fields.hints.redirect_url'),
        purchase_url: I18n.t('models.event_fields.hints.purchase_url'),
        capacity: I18n.t('models.event_fields.hints.capacity'),
        send_order_notifications: I18n.t('models.event_fields.hints.send_order_notifications'),
        reminder_hours_before: I18n.t('models.event_fields.hints.reminder_hours_before'),
        feedback_hours_after: I18n.t('models.event_fields.hints.feedback_hours_after', max: Event::MAX_FEEDBACK_HOURS_AFTER),
        stripe_revenue_adjustment: I18n.t('models.event_fields.hints.stripe_revenue_adjustment'),
        enable_resales: I18n.t('models.event_fields.hints.enable_resales'),
        hide_few_left: I18n.t('models.event_fields.hints.hide_few_left'),
        hide_organisation_footer: I18n.t('models.event_fields.hints.hide_organisation_footer'),
        no_tickets_pdf: I18n.t('models.event_fields.hints.no_tickets_pdf'),
        send_ticketholder_confirmation: I18n.t('models.event_fields.hints.send_ticketholder_confirmation'),
        tax_rate_id: I18n.t('models.event_fields.hints.tax_rate_id'),
        gocardless_instalment_count: I18n.t('models.event_fields.hints.gocardless_instalment_count'),
        hide_unavailable_tickets: I18n.t('models.event_fields.hints.hide_unavailable_tickets'),
        match_phrase: I18n.t('models.event_fields.hints.match_phrase'),
        blank_price_for_free_tickets: I18n.t('models.event_fields.hints.blank_price_for_free_tickets'),
        theme_color: I18n.t('models.event_fields.hints.theme_color'),
        hide_waitlist: I18n.t('models.event_fields.hints.hide_waitlist'),
        allow_ticket_type_waitlists: I18n.t('models.event_fields.hints.allow_ticket_type_waitlists'),
        no_sales_after_end_time: I18n.t('models.event_fields.hints.no_sales_after_end_time'),
        always_show_full_ticket_form: I18n.t('models.event_fields.hints.always_show_full_ticket_form'),
        show_after_start_time: I18n.t('models.event_fields.hints.show_after_start_time'),
        evergreen: I18n.t('models.event_fields.hints.evergreen'),
        update_activity_events: I18n.t('models.event_fields.hints.update_activity_events', fields: (Event::COPY_FIELDS - %w[last_saved_by]).map { |f| Event.human_attribute_name(f).downcase }.to_sentence(last_word_connector: I18n.t('models.event_fields.and_connector'))),
        terms_and_conditions_url: I18n.t('models.event_fields.hints.terms_and_conditions_url'),
        terms_and_conditions: I18n.t('models.event_fields.hints.terms_and_conditions'),
        terms_and_conditions_check_box: I18n.t('models.event_fields.hints.terms_and_conditions_check_box')
      }.merge(email_hints).merge({
                                   recording_email_title: I18n.t('models.event_fields.hints.recording_email_title'),
                                   recording_email_greeting: I18n.t('models.event_fields.hints.recording_email_greeting')
                                 }).merge(analytics_hints)
    end

    def edit_hints
      {}.merge(new_hints)
    end
  end
end
