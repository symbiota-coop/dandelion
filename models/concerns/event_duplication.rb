module EventDuplication
  extend ActiveSupport::Concern

  # Every stored field of an event is in one of these two lists, so a new field can't be left out of a duplicate by
  # forgetting it: test_every_event_field_says_whether_it_is_duplicated fails until it's in one
  DUPLICATED_FIELDS = %w[
    name start_time end_time time_zone location coordinates currency description email theme_color
    activity_id local_group_id organisation_id coordinator_id revenue_sharer_id
    capacity suggested_donation minimum_donation add_a_donation_to donation_text carousel_text
    revenue_share_to_revenue_sharer profit_share_to_organiser profit_share_to_coordinator
    hide_discussion hide_from_carousels hide_few_left hide_organisation_footer hide_unavailable_tickets hide_waitlist
    always_show_full_ticket_form blank_price_for_free_tickets monthly_donors_only no_discounts no_tickets_pdf
    send_ticketholder_confirmation enable_resales allow_ticket_type_waitlists no_sales_after_end_time show_after_start_time
    show_emails opt_in_organisation opt_in_facilitator send_order_notifications minimal_only secret evergreen ask_hear_about
    select_tickets_intro select_tickets_outro select_tickets_title rsvp_button_text thank_you_text
    questions feedback_questions redirect_url purchase_url match_phrase
    terms_and_conditions_url terms_and_conditions terms_and_conditions_check_box
    facebook_pixel_id google_ads_conversion_id google_ads_conversion_label google_ads_enhanced_conversions
    tax_rate_id gocardless_instalment_count reminder_hours_before feedback_hours_after
    extra_info_for_ticket_email extra_info_for_recording_email
    ticket_email_title ticket_email_greeting recording_email_title recording_email_greeting
    reminder_email_title reminder_email_body feedback_email_title feedback_email_body
  ].freeze

  NOT_DUPLICATED_FIELDS = %w[
    _id created_at updated_at slug deleted_at cancelled cancellation_message
    account_id last_saved_by_id organiser_id duplicated_from_id locked
    image_uid page_image_uid
    has_image has_organisation has_recording image_width_unmagic image_height_unmagic page_image_width_unmagic page_image_height_unmagic
    cohosts_ids_cache hosts_ids_cache tag_names_cache sold_out_cache sold_out_due_to_sales_end_cache browsable voyage_embedding ai_tagged
    sent_feedback_requests_at sent_reminders_at sent_star_reminders_at page_views_count locked_error locked_error_provider
    atproto_uri calendar_import_feed_url calendar_import_uid calendar_import_source_url calendar_import_last_synced_at
    oc_slug facebook_event_url gathering_id notes stripe_revenue_adjustment
    featured trending carousel_ids hidden_from_homepage raw_description hide_deleted_filters feedback_activity_id
    direct_charges donations_to_organisation fixed_contribution_gbp cap_gbp promotion_fee_gbp
    profit_share_to_category_steward profit_share_to_social_media refund_deleted_orders
  ].freeze
  # Why each of those stays behind:
  # - The new event's own identity and state: its id, times, slug, deletion and cancellation
  # - Set below for the new event: who made it, whether it's locked, which event it's a copy of
  # - Images: given below as attachments, so the copy gets its own file rather than sharing the original's
  # - Worked out on save, from the image, organisation, recording email or hosts
  # - Caches, embeddings and what's been sent or counted for this event, and its import from a calendar or Bluesky
  # - Links to this event elsewhere: its Open Collective event, its Facebook event; and its gathering, as linking one
  #   adds its ticket buyers to it, which only a gathering admin may do (EventValidation)
  # - Admins' notes, accounting adjustment and what only a site admin sets (featured, the carousels, the homepage, raw
  #   description, hiding the deleted-orders filter, showing another activity's feedback), and the
  #   billing terms an admin agreed for this event (direct charges, donations, fixed contribution, cap, promotion fee)
  # - Shares validation sets to 0 on every new event, and a field no longer used

  # The same for each of its ticket types: sales_end is a date for the original event, and the ticket group is matched
  # by name to the copy's own
  TICKET_TYPE_DUPLICATED_FIELDS = %w[
    name description price range_min range_max quantity slots hidden order max_quantity_per_transaction minimum_monthly_donation
  ].freeze

  TICKET_TYPE_NOT_DUPLICATED_FIELDS = %w[_id created_at updated_at event_id ticket_group_id token sales_end sold_out_cache].freeze

  def duplicate!(account)
    event = Event.create!(
      attributes.slice(*DUPLICATED_FIELDS).merge(
        duplicate: true,
        duplicated_from: self,
        # The original's coordinates and time zone are already those of its location, so neither is looked up again.
        # Without coordinates, its location is geocoded again, and the zone looked up for what that finds
        coordinates_known: true,
        time_zone_known: coordinates.present?,
        locked: true,
        account: account,
        last_saved_by: account,
        organiser: (organiser || account unless revenue_sharer),
        image: image,
        page_image: page_image,
        tag_names: event_tags.pluck(:name),
        update_tag_names: true
      )
    )
    event_tags.each do |event_tag|
      event.event_tagships.create(
        event_tag: event_tag
      )
    end
    event_facilitations.each do |event_facilitation|
      event.event_facilitations.create(
        account: event_facilitation.account
      )
    end
    cohostships.each do |cohostship|
      event.cohostships.create(
        organisation: cohostship.organisation,
        image: cohostship.image
      )
    end
    ticket_groups.each do |ticket_group|
      event.ticket_groups.create(
        name: ticket_group.name,
        capacity: ticket_group.capacity
      )
    end
    ticket_types.each do |ticket_type|
      event.ticket_types.create(
        ticket_type.attributes.slice(*TICKET_TYPE_DUPLICATED_FIELDS).merge(
          ticket_group: (event.ticket_groups.find_by(name: ticket_type.ticket_group.name) if ticket_type.ticket_group)
        )
      )
    end
    event
  end
end
