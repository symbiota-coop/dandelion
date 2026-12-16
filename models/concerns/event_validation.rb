module EventValidation
  extend ActiveSupport::Concern

  class_methods do
    def slug_candidate
      [*('a'..'z')].sample + [*('0'..'9')].sample + [*('a'..'z'), *('0'..'9')].sample(3).join
    end
  end

  included do
    validates_presence_of :name, :currency
    validates_presence_of :start_time, :end_time, :location, unless: :evergreen?
    # Every event has a slug: a blank one is generated before validation. No validates_presence_of, which would make the
    # form require the field
    validates_uniqueness_of :slug
    validates_uniqueness_of :name, scope: [:start_time, :organisation_id], conditions: -> { self.and(deleted_at: nil) }, message: ->(*) { I18n.t('models.event_validation.errors.name_duplicate_event') }, unless: -> { duplicate || evergreen? }
    validates_uniqueness_of :name, scope: [:organisation_id], conditions: -> { self.and(deleted_at: nil, evergreen: true) }, message: ->(*) { I18n.t('models.event_validation.errors.name_duplicate_course') }, if: -> { evergreen? && !duplicate }
    validates_format_of :slug, with: /\A[a-z0-9-]+\z/
    validates_http_url :purchase_url, :facebook_event_url, :redirect_url, :terms_and_conditions_url
    validates_numericality_of :fixed_contribution_gbp, :cap_gbp, greater_than_or_equal_to: 0, allow_nil: true

    before_validation do
      if evergreen?
        self.start_time = nil
        self.end_time = nil
        self.location = 'Online'
        self.reminder_hours_before = nil
        self.feedback_hours_after = nil
        self.no_tickets_pdf = true
      end

      unless locked?
        self.locked_error = nil
        self.locked_error_provider = nil
      end

      self.name = name.strip if name
      self.suggested_donation = suggested_donation.round(2) if suggested_donation
      self.minimum_donation = nil unless suggested_donation
      self.minimum_donation = minimum_donation.round(2) if minimum_donation
      self.organiser = account if account && !revenue_sharer && !organiser && organisation && organisation.stripe_client_id
      self.ai_tagged = false
      self.description = description.gsub('href="www.', 'href="http://www.') if description
      self.suggested_donation = nil if organisation && !organisation.payment_method?
      self.has_organisation = organisation ? true : false
      self.hosts_ids_cache = hosts_ids_for(cohosts_ids_cache)
      self.has_recording = extra_info_for_recording_email || recording_email_greeting || recording_email_title ? true : false

      unless slug
        loop do
          self.slug = self.class.slug_candidate
          break unless Event.unscoped.and(slug: slug).exists?
        end
      end

      errors.add(:activity, I18n.t('models.event_validation.errors.activity_must_belong_to_this_organisation')) if activity && organisation && activity.organisation_id != organisation.id && (new_record? || activity_id_changed?)
      errors.add(:local_group, I18n.t('models.event_validation.errors.local_group_must_belong_to_this_organisation')) if local_group && organisation && local_group.organisation_id != organisation.id && (new_record? || local_group_id_changed?)

      if !duplicate && (new_record? || activity_id_changed? || local_group_id_changed?)
        actor = new_record? ? account : last_saved_by
        org_wide_ok = Organisation.admin_or_event_manager?(organisation, actor)
        errors.add(:organisation, I18n.t('models.event_validation.errors.organisation_you_don_t_have_permission_to')) if new_record? && !local_group && !activity && !organisation&.allow_event_submissions && !org_wide_ok
        errors.add(:activity, I18n.t('models.event_validation.errors.activity_you_don_t_have_permission_to')) if activity && (new_record? || activity_id_changed?) && !can_assign_activity?(actor)
        errors.add(:local_group, I18n.t('models.event_validation.errors.local_group_you_don_t_have_permission_to')) if local_group && (new_record? || local_group_id_changed?) && !can_assign_local_group?(actor)
      end

      errors.add(:update_activity_events, I18n.t('models.event_validation.errors.update_activity_events_you_don_t_have_permission_to')) if update_activity_events.to_s == '1' && !can_bulk_update_activity_events?

      # nil and 0 are equivalent for the numeric fields (they are normalised to 0
      # further down), so re-validating the same object must not count that as a change.
      revenue_setting_changed = lambda do |attr|
        send("#{attr}_changed?") && !(send("#{attr}_was").to_f.zero? && send(attr).to_f.zero?)
      end
      changed_revenue_settings = []
      changed_revenue_settings << :revenue_sharer if revenue_sharer_id_changed?
      changed_revenue_settings << :revenue_share_to_revenue_sharer if revenue_setting_changed.call(:revenue_share_to_revenue_sharer)
      changed_revenue_settings << :stripe_revenue_adjustment if revenue_setting_changed.call(:stripe_revenue_adjustment)
      Event.profit_share_roles.each do |role|
        attr = :"profit_share_to_#{role}"
        changed_revenue_settings << attr if revenue_setting_changed.call(attr)
      end
      # Cohost admins deliberately don't count here (see Event.revenue_settings_admin?).
      if changed_revenue_settings.any? && !duplicate && !Event.revenue_settings_admin?(self, last_saved_by || account)
        changed_revenue_settings.each { |attr| errors.add(attr, I18n.t('models.event_validation.errors.attr_you_cannot_change_this_setting')) }
      end

      # rubocop:disable Dandelion/CallbackDefault -- a form can blank them, which means the default
      self.stripe_revenue_adjustment = 0 unless stripe_revenue_adjustment
      # rubocop:enable Dandelion/CallbackDefault
      # A blank share isn't 0: with a revenue sharer it's refused just below, so a 0% share is one typed on purpose
      self.revenue_share_to_revenue_sharer = 0 unless revenue_sharer
      self.profit_share_to_organiser = 0 if revenue_sharer
      errors.add(:revenue_share_to_revenue_sharer, I18n.t('models.event_validation.errors.revenue_share_to_revenue_sharer_must_be_present_if_a_revenue')) if revenue_sharer && !revenue_share_to_revenue_sharer
      errors.add(:organiser, I18n.t('models.event_validation.errors.organiser_or_revenue_sharer_must_be_set')) if !revenue_sharer && !organiser && organisation && organisation.stripe_client_id

      errors.add(:organisation, I18n.t('models.event_validation.errors.organisation_cannot_be_changed')) if persisted? && organisation_id_changed?
      errors.add(:account, I18n.t('models.event_validation.errors.account_cannot_be_changed')) if persisted? && account_id_changed?
      errors.add(:revenue_sharer, I18n.t('models.event_validation.errors.revenue_sharer_cannot_be_changed_as_the_event')) if persisted? && revenue_sharer_id_changed? && orders.any?
      errors.add(:revenue_share_to_revenue_sharer, I18n.t('models.event_validation.errors.revenue_share_to_revenue_sharer_cannot_be_changed_as_the_event')) if persisted? && revenue_share_to_revenue_sharer_changed? && orders.any?

      errors.add(:tax_rate_id, I18n.t('models.event_validation.errors.tax_rate_id_must_start_with_txr')) if tax_rate_id && !tax_rate_id.starts_with?('txr_')

      if theme_color.present?
        theme_color_normalized = theme_color.start_with?('#') ? theme_color : "##{theme_color}"
        if theme_color_normalized.match?(/\A#[0-9A-Fa-f]{6}\z/)
          self.theme_color = theme_color_normalized
        else
          errors.add(:theme_color, I18n.t('models.event_validation.errors.theme_color_must_be_a_valid_hex_color'))
        end
      end

      errors.add(:revenue_sharer, I18n.t('models.event_validation.errors.revenue_sharer_cannot_be_set_if_organiser_is')) if revenue_sharer && organiser
      errors.add(:revenue_sharer, I18n.t('models.event_validation.errors.revenue_sharer_or_organiser_must_be_set_for')) if organisation && organisation.require_organiser_or_revenue_sharer && !revenue_sharer && !organiser
      errors.add(:revenue_sharer, I18n.t('models.event_validation.errors.revenue_sharer_is_not_connected_to_this_organisation')) if revenue_sharer && !revenue_sharer_organisationship
      self.location = 'Online' if location && location.downcase == 'online'
      errors.add(:revenue_share_to_revenue_sharer, I18n.t('models.event_validation.errors.revenue_share_to_revenue_sharer_must_be_between_0_and_100')) if revenue_share_to_revenue_sharer && (revenue_share_to_revenue_sharer.negative? || revenue_share_to_revenue_sharer > 100)
      # With direct charges the charge is on the revenue sharer's own account, so Stripe takes its fee from them
      errors.add(:revenue_share_to_revenue_sharer, I18n.t('models.event_validation.errors.revenue_share_to_revenue_sharer_can_t_be_0_with_direct')) if revenue_sharer && direct_charges && revenue_share_to_revenue_sharer&.zero?
      errors.add(:capacity, I18n.t('models.event_validation.errors.capacity_must_be_greater_than_0')) if capacity && capacity < 1
      errors.add(:suggested_donation, I18n.t('models.event_validation.errors.suggested_donation_cannot_be_less_than_the_minimum')) if suggested_donation && minimum_donation && suggested_donation < minimum_donation
      errors.add(:oc_slug, I18n.t('models.event_validation.errors.oc_slug_cannot_be_set_until_the_organisation')) if oc_slug && organisation && !organisation.oc_slug
      self.gocardless_instalment_count = nil unless gocardless_instalment_count&.positive?
      errors.add(:gocardless_instalment_count, I18n.t('models.event_validation.errors.gocardless_instalment_count_must_be_between_2_and_24')) if gocardless_instalment_count && (gocardless_instalment_count < 2 || gocardless_instalment_count > 24)
      errors.add(:end_time, I18n.t('models.event_validation.errors.end_time_must_be_after_the_start_time')) if end_time && start_time && end_time <= start_time
      errors.add(:feedback_hours_after, I18n.t('models.event_validation.errors.feedback_hours_after_cannot_be_negative')) if feedback_hours_after&.negative?
      errors.add(:feedback_hours_after, I18n.t('models.event_validation.errors.feedback_hours_after_too_large', max: Event::MAX_FEEDBACK_HOURS_AFTER)) if feedback_hours_after && feedback_hours_after > Event::MAX_FEEDBACK_HOURS_AFTER

      # Category stewards and social media no longer take a share: only events from before keep one
      if new_record?
        self.profit_share_to_category_steward = 0
        self.profit_share_to_social_media = 0
      end
      Event.profit_share_roles.each do |role|
        send("profit_share_to_#{role}=", 0) if send("profit_share_to_#{role}").nil?
      end
      # because the loop below depends on the values first being set in the loop above
      Event.profit_share_roles.each do |role|
        errors.add(:"profit_share_to_#{role}", I18n.t('models.event_validation.errors.profit_share_to_role_must_be_between_0_and_100')) if send("profit_share_to_#{role}") < 0 || send("profit_share_to_#{role}") > 100
        errors.add(:"profit_share_to_#{role}", I18n.t('models.event_validation.errors.profit_share_too_large', percentage: revenue_share_to_organisation)) if Event.profit_share_roles.inject(0) { |sum, r| sum + send("profit_share_to_#{r}") } > revenue_share_to_organisation
      end

      can_change_org_event_flags = Organisation.admin_or_event_manager?(organisation, last_saved_by)
      {
        featured: false,
        show_emails: false
      }.each do |k, v|
        if !duplicate && !can_change_org_event_flags
          if new_record?
            send("#{k}=", v)
          elsif send("#{k}_changed?")
            errors.add(:"#{k}", I18n.t('models.event_validation.errors.k_you_cannot_change_this_setting'))
          end
        end
      end

      # Linking a gathering adds every ticket buyer to it, and its admins see its members' emails, so only someone who
      # can see this event's attendee emails can link one. Checked here, once show_emails has been reset above for those
      # who can't set it, so a new event can't turn it on to get past the check
      if gathering && (new_record? || gathering_id_changed?)
        gathering_actor = last_saved_by || account
        errors.add(:gathering, I18n.t('models.event_validation.errors.gathering_you_don_t_have_permission_to')) unless Gathering.admin?(gathering, gathering_actor) && Event.email_viewer?(self, gathering_actor)
      end

      if image
        begin
          if measure_image?
            self.image_width_unmagic = image.width
            self.image_height_unmagic = image.height
          end
          errors.add(:image, I18n.t('models.event_validation.errors.image_must_be_at_least_992px_wide')) if image_width_unmagic < 800 # legacy images are 800px
          errors.add(:image, I18n.t('models.event_validation.errors.image_must_be_more_wide_than_high')) if image_height_unmagic > image_width_unmagic

          errors.add(:image, I18n.t('models.event_validation.errors.image_required_width', width: organisation.event_image_required_width)) if organisation && organisation.event_image_required_width && image_width_unmagic != organisation.event_image_required_width
          errors.add(:image, I18n.t('models.event_validation.errors.image_required_height', height: organisation.event_image_required_height)) if organisation && organisation.event_image_required_height && image_height_unmagic != organisation.event_image_required_height
        rescue StandardError, Dragonfly::Shell::CommandFailed
          errors.add(:image, I18n.t('models.event_validation.errors.image_is_not_supported_or_corrupted'))
        end
      end
    end

    after_validation do
      if location_changed?
        if location
          geocode || (self.coordinates = nil) unless coordinates_known && coordinates
          if coordinates
            self.time_zone = begin
              Timezone.lookup(*coordinates.reverse)
            rescue Timezone::Error::InvalidZone, Timezone::Error::InvalidConfig, Timezone::Error::Google
              nil
            end
          end
        else
          self.coordinates = nil
        end
      end
    end

    # A copy shows which event it was copied from until it's first saved, so it's not mistaken for the original.
    # Cleared before save rather than before validation, so a save that fails validation keeps the banner
    before_save do
      self.duplicated_from = nil if duplicated_from_id && persisted?
    end

    after_save do
      update_embedding_with_retries if Padrino.env == :production
    end

    handle_asynchronously :update_embedding_with_retries
  end

  def safe_redirect_url
    redirect_url if redirect_url && HttpUrl.valid?(redirect_url)
  end

  def update_embedding_with_retries
    attempts = 0
    begin
      attempts += 1
      embedding = OpenRouter.embedding(to_public_markdown, input_type: 'search_document')
      set(voyage_embedding: embedding)
    rescue StandardError => e
      retry if attempts < 3
      ErrorReporting.capture_exception(e)
    end
  end
end
