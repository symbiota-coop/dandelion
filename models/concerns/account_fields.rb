module AccountFields
  extend ActiveSupport::Concern

  included do
    attr_accessor :password, :postcode, :country, :skip_confirmation_email, :skip_geocoding

    field :name, type: String
    field :name_transliterated, type: String
    field :email, type: String
    field :phone, type: String
    field :username, type: String
    field :website, type: String
    field :gender, type: String
    field :date_of_birth, type: Date
    field :dietary_requirements, type: String
    field :time_zone, type: String
    field :crypted_password, type: String
    field :image_uid, type: String
    field :has_image, type: Mongoid::Boolean
    field :sign_ins_count, type: Integer, default: 0
    field :link_token, type: String # the token in the links of every email; was sign_in_token
    field :sign_in_code_digest, type: String
    field :sign_in_code_nonce, type: String
    field :sign_in_code_expires_at, type: Time
    field :session_token, type: String
    field :api_key, type: String
    field :ics_key, type: String
    field :last_active, type: Time
    field :last_checked_notifications, type: Time
    field :last_checked_messages, type: Time
    field :location, type: String
    field :coordinates, type: Array
    # The smallest map hexagon coordinates is in (MapHexagons.key), for maps of many accounts to count by
    field :map_hex, type: String
    field :default_currency, type: String
    field :locale, type: String # the UI's language (Translation::LOCALES), blank for the browser's
    field :organisation_ids_cache, type: Array
    field :organisation_ids_public_cache, type: Array
    field :subscribed_organisation_ids_cache, type: Array
    field :unsubscribed_organisation_ids_cache, type: Array
    field :bio, type: String
    field :can_message, type: Mongoid::Boolean
    field :blocked_from_messaging, type: Mongoid::Boolean
    field :failed_sign_in_attempts, type: Integer
    field :password_sign_in_paused_until, type: Time
    field :minimal_head, type: String
    field :theme_color, type: String
    field :stripe_subscription_id, type: String
    field :feedback_summary, type: String
    field :feedback_summary_last_refreshed_at, type: Time
    field :feedback_summary_requested_at, type: Time
    field :feedback_summary_failed_at, type: Time
    field :youtube_video_url, type: String
    field :sent_first_event_email, type: Time
    field :event_feedbacks_as_facilitator_count, type: Integer
    field :event_feedbacks_as_facilitator_average_rating, type: Float
    field :past_events_as_facilitator_count, type: Integer
    field :event_tag_names, type: Array
    %w[email_confirmed updated_profile admin unsubscribed unsubscribed_messages unsubscribed_feedback unsubscribed_reminders block_reply_by_email hidden seen_intro_tour has_signed_in legacy_sessions_revoked ended_sessions_for_email_sign_in confirm_email_prompt_owed].each do |b|
      field b.to_sym, type: Mongoid::Boolean
    end

    privacyables.each do |p|
      # A date of birth starts shown only to its account, as default_privacy_level, stored so the account's choice is kept
      field :"#{p}_privacy", type: String, default: ('Only me' if p == 'date_of_birth')
    end
  end

  GENDERS = ['Woman', 'Man', 'Agender', 'Androgynous', 'Bigender', 'Cis Man', 'Cis Woman', 'Genderfluid', 'Genderqueer', 'Gender Nonconforming', 'Hijra', 'Intersex', 'Non-binary', 'Other', 'Pangender', 'Transfeminine', 'Transgender', 'Transmasculine', 'Transsexual', 'Trans Man', 'Trans Woman', 'Two Spirit'].freeze

  class_methods do
    def human_attribute_name(attr, options = {})
      {
        name: I18n.t('models.account_fields.attribute_names.name'),
        image: I18n.t('models.account_fields.attribute_names.image'),
        phone: I18n.t('models.account_fields.attribute_names.phone'),
        unsubscribed: I18n.t('models.account_fields.attribute_names.unsubscribed'),
        unsubscribed_messages: I18n.t('models.account_fields.attribute_names.unsubscribed_messages'),
        unsubscribed_feedback: I18n.t('models.account_fields.attribute_names.unsubscribed_feedback'),
        unsubscribed_reminders: I18n.t('models.account_fields.attribute_names.unsubscribed_reminders'),
        hidden: I18n.t('models.account_fields.attribute_names.hidden'),
        hear_about: I18n.t('models.account_fields.attribute_names.hear_about'),
        locale: I18n.t('models.account_fields.attribute_names.locale')
      }[attr.to_sym] || super
    end

    def new_hints
      {
        location: I18n.t('models.account_fields.hints.location'),
        date_of_birth: I18n.t('models.account_fields.hints.date_of_birth'),
        username: I18n.t('models.account_fields.hints.username'),
        phone: I18n.t('models.account_fields.hints.phone')
      }
    end

    def edit_hints
      {
        password: I18n.t('models.account_fields.edit_hints.password')
      }.merge(new_hints)
    end

    # Each country's English name (which is stored, and geocoded), named in the page's language
    def countries
      locale = I18n.locale.to_s.split('-').first
      [''] + ISO3166::Country.all.map { |country| [country.translation(locale) || country.to_s, country.to_s] }.sort_by { |name, _| I18n.transliterate(name) }
    end

    def privacyables
      %w[email location phone website date_of_birth gender bio last_active organisations local_groups activities gatherings following followers]
    end

    # Who sees a privacyable field (viewable?)
    def privacy_levels
      ['Only me', 'People I follow', 'Public']
    end

    # The level a privacyable field with none set has (Account#privacy_level): a date of birth is shown only to its
    # account, as the sign up form promises, and the rest are public
    def default_privacy_level(privacyable)
      privacyable.to_s == 'date_of_birth' ? 'Only me' : 'Public'
    end

    # Accounts whose age others may see, for lists of birthdays: an account with no date of birth privacy set shows it
    # only to itself (default_privacy_level)
    def age_shown_to_others
      self.and(:date_of_birth_privacy.in => privacy_levels - ['Only me'])
    end

    # Accounts in a list of birthdays for viewer: those not hidden with a date of birth, and whose age others may see,
    # unless viewer is a site admin, who sees every age (viewable?)
    def birthdays_shown_to(viewer)
      with_date_of_birth = self.and(:hidden => false, :date_of_birth.ne => nil)
      viewer&.admin? ? with_date_of_birth : with_date_of_birth.age_shown_to_others
    end

    # Accounts whose location (their hexagon) a map shows viewer, chosen in the query: those whose location is public
    # (no privacy set counts as public, Account#privacy_level) and whose profile isn't private (Account#private?),
    # viewer's own, and also: the ids of those who share theirs with viewer in a gathering (Membership#shares?). A site
    # admin sees every location (viewable?). /points/Account opens the same ones (location_point_viewable?)
    def location_shown_to(viewer, also: [])
      return all if viewer&.admin?

      any_of({ :location_privacy.in => ['Public', nil], :has_signed_in => true, :hidden => false }, { :id.in => [viewer&.id, *also].compact })
    end

    # The English name is stored; each is shown in the page's language
    def genders
      [''] + GENDERS.map { |gender| [gender_name(gender), gender] }
    end

    def gender_name(gender)
      return gender unless GENDERS.include?(gender)

      I18n.t("models.account_fields.genders.#{gender.downcase.gsub(/\W+/, '_')}")
    end
  end

  # Who sees a privacyable field: the level the account chose, or the field's default if it chose none. Everything that
  # shows a field, or what its level is, goes through this (viewable?, accounts/_privacyable)
  def privacy_level(privacyable)
    send("#{privacyable}_privacy") || self.class.default_privacy_level(privacyable)
  end
end
