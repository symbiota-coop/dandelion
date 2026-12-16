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
      {
        description: 'Public event description',
        name: 'Event title',
        slug: 'Short URL',
        email: 'Contact email',
        questions: 'Further questions to ask on the order form',
        facebook_event_url: 'Facebook event URL',
        show_emails: 'Allow all event admins to view email addresses of attendees',
        opt_in_organisation: 'Allow people to opt in to emails from the host organisation(s)',
        opt_in_facilitator: 'Allow people to opt in to emails from facilitators',
        redirect_url: 'Redirect URL after successful payment',
        add_a_donation_to: 'Text beside donation field',
        donation_text: 'Text below donation field',
        start_time: 'Start date/time',
        end_time: 'End date/time',
        extra_info_for_ticket_email: 'Extra info for order confirmation email',
        extra_info_for_recording_email: 'Extra info for order confirmation email',
        purchase_url: 'Ticket purchase URL',
        no_discounts: 'No discounts for monthly donors',
        notes: 'Private notes',
        ask_hear_about: 'Ask people how they heard about the event',
        capacity: 'Total capacity',
        gathering_id: 'Add people that buy tickets to this gathering',
        send_order_notifications: 'Send email notifications of orders and waitlist registrations',
        reminder_hours_before: 'Hours before the event to send the reminder email',
        feedback_hours_after: 'Hours after the event to send the feedback request email',
        oc_slug: 'Open Collective event slug',
        no_tickets_pdf: "Don't include tickets PDF in confirmation email",
        send_ticketholder_confirmation: 'Send order confirmation to other ticketholders',
        hide_few_left: "Hide 'few tickets left' labels",
        rsvp_button_text: 'RSVP button',
        thank_you_text: 'Thank you text',
        tax_rate_id: 'Stripe tax rate ID',
        gocardless_instalment_count: 'GoCardless instalments',
        carousel_text: 'Preview text',
        page_image: 'Event page image',
        match_phrase: 'Dropdown match phrase',
        minimal_only: 'Show only in embeds',
        theme_color: 'Theme color',
        hide_waitlist: 'Hide waitlist',
        allow_ticket_type_waitlists: 'Waitlists for ticket types',
        no_sales_after_end_time: 'No sales after event ends',
        show_after_start_time: 'Show after start time',
        evergreen: 'Evergreen',
        update_activity_events: 'Update all future events in this activity with the same key information',
        terms_and_conditions_url: 'Terms and conditions URL',
        terms_and_conditions: 'Terms and conditions'
      }.merge(email_human_attribute_names).merge({
                                                   recording_email_title: 'Order confirmation email subject for the recording of the event',
                                                   recording_email_greeting: 'Order confirmation email greeting for the recording of the event'
                                                 }).merge(analytics_human_attribute_names)[attr.to_sym] || super
    end

    def new_hints
      {
        slug: 'Lowercase letters, numbers and dashes only (no spaces)',
        image: 'At least 992px wide, and more wide than high. Use JPEG for best results (will be converted to JPEG if necessary)',
        start_time: "in &hellip; (your profile's time zone)",
        end_time: "in &hellip; (your profile's time zone)",
        add_a_donation_to: "Text to display beside the 'Add a donation' field (leave blank to use organisation default)",
        location: 'Determines what time zone to display the event in. Make sure the country is part of the location',
        oc_slug: 'Event slug for taking payments via Open Collective',
        donation_text: "Text to display below the 'Add a donation' field  (leave blank to use organisation default)",
        carousel_text: 'Text to show on event listings or when hovering over the event in a carousel',
        page_image: 'Shown on the event page in place of the image above, which listings and carousels keep showing. At least 992px wide, and more wide than high',
        select_tickets_title: 'Title of the Select Tickets panel (default: Select tickets)',
        select_tickets_intro: 'Text to show at the top of the Select Tickets panel',
        select_tickets_outro: 'Text to show at the bottom of the Select Tickets panel',
        rsvp_button_text: 'Title of the RSVP button for free tickets',
        thank_you_text: 'Shown on the thank you page after a successful booking',
        ask_hear_about: 'Ask people how they heard about the event on the order form',
        suggested_donation: 'If this is blank, the donation field will not be shown',
        extra_info_for_ticket_email: 'This is the place to enter Zoom links, directions to the venue, etc.',
        extra_info_for_recording_email: 'This is the place to enter the link to the recording.',
        featured: "Feature the event in a carousel on the organisation's events page",
        secret: 'Hide the event from all public listings',
        locked: 'Make the event visible to admins only',
        hide_discussion: 'Hide the private discussion for attendees and facilitators',
        hide_from_carousels: 'Hide the event from carousels',
        show_emails: 'Allow all event admins to view attendee emails (by default, only organisation admins and event managers see them)',
        opt_in_organisation: 'Allow people to opt in to receive emails from host organisation(s)',
        opt_in_facilitator: "Allow people to opt in to receive emails from any facilitators' personal lists",
        monthly_donors_only: 'Only allow people making a monthly donation to the organisation to purchase tickets',
        no_discounts: "Don't apply usual discounts for the organisation's monthly donors",
        redirect_url: 'Optional http(s) URL. By default people will be shown a thank you page on Dandelion.',
        purchase_url: "URL where people can buy tickets (if you're not selling tickets on Dandelion)",
        capacity: 'Caps the total number of places across all ticket types. Each ticket type can take up a different number of places. Optional',
        send_order_notifications: 'Send email notifications of orders and waitlist registrations to event facilitators',
        reminder_hours_before: 'Number of hours before the event to send the reminder email. Leave blank to skip the reminder.',
        feedback_hours_after: "Number of hours after the event ends to send the feedback request email (maximum: #{Event::MAX_FEEDBACK_HOURS_AFTER}, or 30 days). Leave blank to send when the event ends.",
        stripe_revenue_adjustment: 'Positive or negative adjustment to the revenue reported by Stripe, e.g. +20 or -10',
        enable_resales: 'Allow ticketholders to resell tickets via the event when it, or their ticket type or group, sells out',
        hide_few_left: "Hide the 'few tickets left' labels at checkout when tickets are running low",
        hide_organisation_footer: 'Hide the organisation footer in the event confirmation email',
        no_tickets_pdf: 'Skip the PDF attachment in the confirmation email',
        send_ticketholder_confirmation: 'When someone provides a ticketholder email on the order confirmation page, also email that person the order confirmation',
        tax_rate_id: 'Stripe tax rate ID to apply to ticket purchases',
        gocardless_instalment_count: 'Split the ticket price into this many monthly Direct Debit payments (2–24). Shown at checkout for GBP and EUR events. Tickets are emailed when the mandate and payment schedule are set up. Leave blank to hide this option.',
        hide_unavailable_tickets: 'Hide tickets that have sold out or where sales have ended',
        match_phrase: 'Create a dropdown on the event page with future events containing this term',
        blank_price_for_free_tickets: 'Show a blank price for free tickets instead of zero',
        theme_color: 'Theme color for the event page',
        hide_waitlist: "Don't show a waitlist when the event is sold out",
        allow_ticket_type_waitlists: 'Allow people to join waitlists for each ticket type, once the ticket type is sold out',
        no_sales_after_end_time: 'Prevent ticket sales after the event end time, regardless of individual ticket type settings',
        always_show_full_ticket_form: 'Always show the full ticket form, even if there is only one free ticket type',
        show_after_start_time: 'Keep showing the event in listings after the start time has passed',
        evergreen: 'Mark as evergreen/on-demand, with no dates or location',
        update_activity_events: "Applies to #{(Event::COPY_FIELDS - %w[last_saved_by]).map { |f| Event.human_attribute_name(f).downcase }.to_sentence(last_word_connector: ' and ')}",
        terms_and_conditions_url: "Link to this event's terms and conditions of sale (leave blank to use organisation default)",
        terms_and_conditions: 'Terms and conditions to display on the ticket purchase page (leave blank to use organisation default)',
        terms_and_conditions_check_box: 'Require attendees to check a box to confirm they have read and agree to the terms and conditions (applies when event-level terms are set)'
      }.merge(email_hints).merge({
                                   recording_email_title: 'Custom subject line for the order confirmation email for the recording of the event.',
                                   recording_email_greeting: 'Custom greeting for the order confirmation email for the recording of the event.'
                                 }).merge(analytics_hints)
    end

    def edit_hints
      {}.merge(new_hints)
    end
  end
end
