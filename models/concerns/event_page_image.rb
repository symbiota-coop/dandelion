# An image the event's own page shows in place of its image, set from the event form, so the page can have, say, a wide,
# short banner while listings, carousels, link previews and calendars keep showing the event's image
module EventPageImage
  extend ActiveSupport::Concern

  included do
    field :page_image_uid, type: String
    field :page_image_width_unmagic, type: Integer
    field :page_image_height_unmagic, type: Integer

    dragonfly_accessor :page_image do
      after_assign do |attachment|
        image_span('assign') do
          case ImageWithValidation.screen(attachment)
          when :too_large then @page_image_too_large = true
          when :format_not_allowed then @page_image_format_not_allowed = true
          end
        end
      end
    end

    before_validation :validate_page_image
  end

  # The image the event page shows, with its width and height: a cohost's own image comes first on its view of the page,
  # then the event's page image, then its image
  def page_image_for(cohost)
    cohostship = cohost && cohostships.detect { |c| c.organisation_id == cohost.id }
    if cohostship&.image
      { image: cohostship.image, width: cohostship.image_width_unmagic, height: cohostship.image_height_unmagic }
    elsif page_image
      { image: page_image, width: page_image_width_unmagic, height: page_image_height_unmagic }
    elsif image
      { image: image, width: image_width_unmagic, height: image_height_unmagic }
    end
  end

  private

  def validate_page_image
    errors.add(:page_image, I18n.t('models.event_page_image.errors.page_image_must_be_smaller_than_20_mb')) if @page_image_too_large
    errors.add(:page_image, I18n.t('models.event_page_image.errors.page_image_format_not_allowed', formats: ImageSignature::FORMATS)) if @page_image_format_not_allowed
    return unless page_image

    new_image = page_image_changed? || page_image_uid_changed?
    image_span('validate') do
      if new_image || !page_image_width_unmagic || !page_image_height_unmagic
        unless page_image.image?
          errors.add(:page_image, I18n.t('models.event_page_image.errors.page_image_must_be_an_image'))
          next
        end

        page_image.name = "#{SecureRandom.uuid}.#{page_image.format}" if new_image
        self.page_image_width_unmagic = page_image.width
        self.page_image_height_unmagic = page_image.height
      end
      errors.add(:page_image, I18n.t('models.event_page_image.errors.page_image_must_be_at_least_992px_wide')) if page_image_width_unmagic < 992
      errors.add(:page_image, I18n.t('models.event_page_image.errors.page_image_must_be_more_wide_than_high')) if page_image_height_unmagic > page_image_width_unmagic
    rescue StandardError, Dragonfly::Shell::CommandFailed
      errors.add(:page_image, I18n.t('models.event_page_image.errors.page_image_is_not_supported_or_corrupted'))
    end
  end
end
