# An image carousels show in place of the event's image, so its page can have a wide, short banner while carousels
# show one that fits them. It's set on its own page (/e/:slug/carousel_image), not the event form
module EventCarouselImage
  extend ActiveSupport::Concern

  included do
    field :carousel_image_uid, type: String
    field :carousel_image_width_unmagic, type: Integer
    field :carousel_image_height_unmagic, type: Integer

    dragonfly_accessor :carousel_image do
      after_assign do |attachment|
        image_span('assign') do
          case ImageWithValidation.screen(attachment)
          when :too_large then @carousel_image_too_large = true
          when :format_not_allowed then @carousel_image_format_not_allowed = true
          end
        end
      end
    end

    before_validation :validate_carousel_image
  end

  # The image a carousel shows, with its width and height: a cohost's own image comes first in its carousels (given as
  # cohostship too, for the link to say which cohost), then the event's carousel image, then its image
  def carousel_image_for(cohost)
    cohostship = cohost && cohostships.detect { |c| c.organisation_id == cohost.id }
    if cohostship&.image
      { image: cohostship.image, width: cohostship.image_width_unmagic, height: cohostship.image_height_unmagic, cohostship: cohostship }
    elsif carousel_image
      { image: carousel_image, width: carousel_image_width_unmagic, height: carousel_image_height_unmagic }
    elsif image
      { image: image, width: image_width_unmagic, height: image_height_unmagic }
    end
  end

  private

  def validate_carousel_image
    errors.add(:carousel_image, 'must be smaller than 20 MB') if @carousel_image_too_large
    errors.add(:carousel_image, "must be a #{ImageSignature::FORMATS} image") if @carousel_image_format_not_allowed
    return unless carousel_image

    new_image = carousel_image_changed? || carousel_image_uid_changed?
    image_span('validate') do
      if new_image || !carousel_image_width_unmagic || !carousel_image_height_unmagic
        unless carousel_image.image?
          errors.add(:carousel_image, 'must be an image')
          next
        end

        carousel_image.name = "#{SecureRandom.uuid}.#{carousel_image.format}" if new_image
        self.carousel_image_width_unmagic = carousel_image.width
        self.carousel_image_height_unmagic = carousel_image.height
      end
      errors.add(:carousel_image, 'must be at least 992px wide') if carousel_image_width_unmagic < 992
      errors.add(:carousel_image, 'must be more wide than high') if carousel_image_height_unmagic > carousel_image_width_unmagic
      # An organisation's required size keeps its carousels' images alike
      errors.add(:carousel_image, "must be #{organisation.event_image_required_width}px wide") if organisation&.event_image_required_width && carousel_image_width_unmagic != organisation.event_image_required_width
      errors.add(:carousel_image, "must be #{organisation.event_image_required_height}px high") if organisation&.event_image_required_height && carousel_image_height_unmagic != organisation.event_image_required_height
    rescue StandardError, Dragonfly::Shell::CommandFailed
      errors.add(:carousel_image, 'is not supported or corrupted')
    end
  end
end
