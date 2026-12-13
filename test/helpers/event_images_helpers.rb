# Images for tests of what events show
module EventImagesHelpers
  # Stored directly, as an earlier upload would have left it, so the test needs no image processing. Gives a fresh copy:
  # the one in hand has already read its image as nil
  def store_image(record)
    record.set(image_uid: Dragonfly.app.store(File.binread('app/assets/images/test-event.jpg')), image_width_unmagic: 1920, image_height_unmagic: 1080)
    record.class.find(record.id)
  end
end
