module AccountValidation
  extend ActiveSupport::Concern

  included do
    validates_presence_of :name, :username, :email
    validates_uniqueness_of :email
    validates_presence_of :password, if: :password_required
    validates_length_of :password, minimum: 8, if: :password_required

    validates_format_of :username, with: /\A[a-z0-9_]+\z/
    validates_inclusion_of :locale, in: Translation::LOCALES.keys, allow_blank: true
    validates_uniqueness_of :username
    validates_http_url :website

    before_validation do
      self.username = Account.generate_username unless username

      self.api_key = SecureRandom.uuid unless api_key.present?
      self.ics_key = SecureRandom.uuid unless ics_key.present?

      self.name = username unless name
      self.name = name.split('@').first if name && name.include?('@')

      generate_link_token unless link_token

      self.location = "#{postcode}, #{country}" if postcode && country
      self.name = name.strip if name
      self.name_transliterated = I18n.transliterate(name) if name
      self.username = username.downcase if username
      # Links made before accounts' URLs used usernames name them by id, which find_by_slug_or_id tries first
      errors.add(:username, I18n.t('models.account_validation.errors.username_can_t_look_like_an_account')) if username_changed? && username && BSON::ObjectId.legal?(username)
      self.email = email.downcase.strip if email

      if email_changed?
        e = EmailAddress.error(email)
        errors.add(:email, "- #{e}") if e
        self.email_confirmed = false
        self.ended_sessions_for_email_sign_in = false # the new address's owner gets their own first sign in (Account#end_sessions_for_first_email_sign_in!)
        self.confirm_email_prompt_owed = false
      end

      # Signal confirmations go only to numbers with their country code (SignalMessaging#normalize_phone). Checked only
      # when it changes, so accounts with older numbers still save
      errors.add(:phone, I18n.t('models.account_validation.errors.phone_must_start_with_the_country_code')) if phone_changed? && phone && !phone.strip.start_with?('+', '00')

      %w[email phone location].each do |p|
        send("#{p}_privacy=", 'People I follow') unless send("#{p}_privacy")
      end

      errors.add(:bio, I18n.t('models.account_validation.errors.bio_cannot_contain_links_yet_as_an')) if !live_player? && (bio =~ %r{https?://})

      # As NFKC, so lookalikes (＠, ＄, ｈｔｔｐｓ：／／) count too. An ASCII @ was cut off above
      normalized_name = name&.unicode_normalize(:nfkc)
      %w[$ @ www. http:// https://].each do |s|
        errors.add(:name, I18n.t('models.account_validation.errors.name_must_not_contain', word: s)) if normalized_name&.include?(s)
      end
      # errors.add(:name, I18n.t('models.account_validation.errors.name_must_not_contain_digits')) if self.name and self.name =~ /\d/

      # If there's no password, just set one. Nobody is given it, so it's hashed at BCrypt's minimum cost
      # (see Account#encrypt_password)
      self.password = @unused_password = Account.generate_password if !password && !crypted_password

      errors.add(:date_of_birth, I18n.t('models.account_validation.errors.date_of_birth_is_invalid')) if age && age <= 0
    end

    after_validation do
      if location_changed?
        if !location
          self.coordinates = nil
        elsif !skip_geocoding
          look_up_coordinates_and_time_zone
        end
      end
    end

    before_save do
      self.map_hex = MapHexagons.key(coordinates) if coordinates_changed? || (coordinates && !map_hex)
    end
  end

  def look_up_coordinates_and_time_zone
    geocode || (self.coordinates = nil)
    return unless coordinates

    self.time_zone = begin
      Timezone.lookup(*coordinates.reverse)
    rescue Timezone::Error::InvalidZone, Timezone::Error::InvalidConfig, Timezone::Error::Google
      nil
    end
  end

  # For accounts saved with skip_geocoding (checkout), run in the background. Also joins the local groups of
  # organisations the account has joined, which found no coordinates to match when it joined them
  def geocode_location!
    look_up_coordinates_and_time_zone
    set(coordinates: coordinates, map_hex: MapHexagons.key(coordinates), time_zone: time_zone)
    organisationships.and(unsubscribed: false).each(&:associate_with_relevant_local_groups!)
  end
end
