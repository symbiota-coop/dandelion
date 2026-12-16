module OrganisationValidation
  extend ActiveSupport::Concern

  included do
    validates_presence_of :name, :slug, :currency
    validates_uniqueness_of :slug
    validates_format_of :slug, with: /\A[a-z0-9-]+\z/
    validates_http_url :website, :become_a_member_url, :terms_and_conditions_url
    validates_numericality_of :fixed_contribution_gbp, :percent_requested, greater_than_or_equal_to: 0, allow_nil: true

    before_validation do
      %w[name mailgun_api_key mailgun_webhook_signing_key calendar_import_urls].each do |f|
        send("#{f}=", send(f).strip) if send(f)
      end

      self.paid_up = true if new_record?
      self.currency = ENV['DEFAULT_CURRENCY'] unless currency
      %w[ticket_email_title ticket_email_greeting recording_email_title recording_email_greeting reminder_email_title reminder_email_body feedback_email_title feedback_email_body].each do |f|
        send("#{f}=", send("#{f}_default")) unless send(f)
      end
      errors.add(:affiliate_credit_percentage, I18n.t('models.organisation_validation.errors.affiliate_credit_percentage_must_be_between_1_and_100')) if affiliate_credit_percentage && (affiliate_credit_percentage < 1 || affiliate_credit_percentage > 100)

      if mailgun_domain
        self.mailgun_domain = mailgun_domain.strip.downcase.sub(%r{\A[a-z]+://}, '').split('/').first
        if !mailgun_domain || !mailgun_domain.match?(/\A[a-z0-9-]+(\.[a-z0-9-]+)+\z/)
          errors.add(:mailgun_domain, I18n.t('models.organisation_validation.errors.mailgun_domain_must_be_a_domain_like_mg'))
        elsif mailgun_domain.match?(/\Aapi(\.eu)?\.mailgun\.net\z/)
          errors.add(:mailgun_domain, I18n.t('models.organisation_validation.errors.mailgun_domain_must_be_your_sending_domain_from'))
        end
      end
      errors.add(:mailgun_domain, I18n.t('models.organisation_validation.errors.mailgun_domain_must_not_be_a_sandbox_domain')) if mailgun_domain && mailgun_domain.starts_with?('sandbox') && mailgun_domain.ends_with?('mailgun.org')

      errors.add(:mailgun_domain, I18n.t('models.organisation_validation.errors.mailgun_domain_must_be_provided_if_other_mailgun')) if (mailgun_api_key || mailgun_region) && !mailgun_domain
      errors.add(:mailgun_api_key, I18n.t('models.organisation_validation.errors.mailgun_api_key_must_be_provided_if_other_mailgun')) if (mailgun_domain || mailgun_region) && !mailgun_api_key
      errors.add(:mailgun_region, I18n.t('models.organisation_validation.errors.mailgun_region_must_be_provided_if_other_mailgun')) if (mailgun_domain || mailgun_api_key) && !mailgun_region

      errors.add(:event_image_required_width, I18n.t('models.organisation_validation.errors.event_image_required_width_must_be_greater_than_0')) if event_image_required_width && event_image_required_width <= 0
      errors.add(:event_image_required_height, I18n.t('models.organisation_validation.errors.event_image_required_height_must_be_greater_than_0')) if event_image_required_height && event_image_required_height <= 0

      self.referrer_id = nil if referrer_id && account_id && referrer_id == account_id
      self.referred_at = Time.now if referrer_id && referrer_id_changed?

      calendar_import_urls_a.each do |calendar_import_url|
        Organisation.normalize_feed_url(calendar_import_url)
      rescue OrganisationCalendarImports::ConfigurationError => e
        errors.add(:calendar_import_urls, "#{calendar_import_url}: #{e.message}")
      end

      if theme_color.present?
        theme_color_normalized = theme_color.start_with?('#') ? theme_color : "##{theme_color}"
        if theme_color_normalized.match?(/\A#[0-9A-Fa-f]{6}\z/)
          self.theme_color = theme_color_normalized
        else
          errors.add(:theme_color, I18n.t('models.organisation_validation.errors.theme_color_must_be_a_valid_hex_color'))
        end
      end

      if measure_image?
        begin
          self.image_width_unmagic = image.width
          self.image_height_unmagic = image.height
        rescue StandardError, Dragonfly::Shell::CommandFailed
          errors.add(:image, I18n.t('models.organisation_validation.errors.image_is_not_supported_or_corrupted'))
        end
      end
    end

    after_validation do
      if location_changed?
        if location
          geocode || (self.coordinates = nil)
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
  end
end
