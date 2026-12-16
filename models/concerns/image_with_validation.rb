module ImageWithValidation
  extend ActiveSupport::Concern

  MAX_IMAGE_BYTES = 20 * 1024 * 1024

  included do
    # Both before dragonfly_accessor's own before_save: storing the image marks it unchanged, so whether to warm its
    # derivatives is decided first, and dragonfly_accessor's then finds it stored
    before_save :set_warm_image_derivatives
    before_save :store_image

    dragonfly_accessor :image do
      after_assign do |attachment|
        image_span('assign') do
          case ImageWithValidation.screen(attachment)
          when :too_large then @image_too_large = true
          when :format_not_allowed then @image_format_not_allowed = true
          end
        end
      end
    end

    after_save :warm_image_derivatives, if: :warm_image_derivatives_after_save?
    handle_asynchronously :warm_image_derivatives

    before_validation :validate_image_format
    before_validation :validate_image_size
    before_validation :set_has_image
  end

  class_methods do
    def prewarmed_image_derivative_sizes
      []
    end

    def prewarm_opengraph_image_derivative?
      false
    end
  end

  # Refuses an assigned file that's too large or not an allowed format, returning why, and turns an image into a JPEG
  # of at most 1920px. Other attachments of an image (Event#page_image) are screened the same way
  def self.screen(attachment)
    if attachment.size.to_i > MAX_IMAGE_BYTES
      attachment.assign(nil)
      :too_large
    elsif !ImageSignature.allowed?(attachment)
      # Before libvips reads it (image? and format read its header)
      attachment.assign(nil)
      :format_not_allowed
    elsif attachment.image?
      # Always written as a JPEG, whatever its name says: a JPEG named .png (as Luma's image CDN serves them) or
      # .heic is one
      attachment.process!(:thumb, '1920x1920>', 'format' => 'jpeg')
      attachment.name = "#{SecureRandom.uuid}.jpeg"
      nil
    end
  end

  # Assigned in this request (an upload or image_url), or its uid set directly (a duplicated event's copied image)
  def image_new?
    image_changed? || image_uid_changed?
  end

  # Reading an image's width, height or format downloads the original from S3 (libvips then reads only its header),
  # so validations do it only for a new image, or one not measured yet
  def measure_image?
    image && (image_new? || !image_width_unmagic || !image_height_unmagic)
  end

  # libvips and S3 run outside Mongo and Net::HTTP, so they don't make spans of their own:
  # these show where an image upload's time goes in a trace
  def image_span(action, &)
    Sentry.with_child_span(op: "image.#{action}", description: "#{self.class.name} image", &)
  end

  private

  # Storing applies the processing assigning queued up (converting and resizing), then writes to S3
  def store_image
    return unless image_changed?

    image_span('store') { dragonfly_attachments[:image].save! }
  end

  def set_warm_image_derivatives
    @warm_image_derivatives_after_save = image.present? && image_changed?
    true
  end

  def warm_image_derivatives_after_save?
    @warm_image_derivatives_after_save
  end

  def warm_image_derivatives
    return unless image

    image_derivative_sizes.each { |size| image.thumb(size).url }
    image.encode('jpg', '-quality 90').thumb('1200x630').url if warm_opengraph_image_derivative?
  rescue Dragonfly::Job::Fetch::NotFound
    # The image was replaced or removed after this job was queued, deleting its original; the new image queues its own
    nil
  rescue StandardError, Dragonfly::Shell::CommandFailed => e
    ErrorReporting.capture_exception(e, context: { model: self.class.name, id: id.to_s })
  end

  def image_derivative_sizes
    self.class.prewarmed_image_derivative_sizes
  end

  def warm_opengraph_image_derivative?
    self.class.prewarm_opengraph_image_derivative?
  end

  def set_has_image
    self.has_image = image.present?
  end

  def validate_image_size
    errors.add(:image, I18n.t('models.image_with_validation.errors.image_must_be_smaller_than_20_mb')) if @image_too_large
    errors.add(:image, I18n.t('models.image_with_validation.errors.image_format_not_allowed', formats: ImageSignature::FORMATS)) if @image_format_not_allowed
  end

  def validate_image_format
    return unless image && image_new?

    image_span('validate') do
      if image.image?
        image.name = "#{SecureRandom.uuid}.#{image.format}"
      else
        errors.add(:image, I18n.t('models.image_with_validation.errors.image_must_be_an_image'))
      end
    rescue StandardError, Dragonfly::Shell::CommandFailed
      errors.add(:image, I18n.t('models.image_with_validation.errors.image_is_not_supported_or_corrupted'))
    end
  end
end
