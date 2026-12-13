require_relative '../test_config'
require_relative '../helpers/event_images_helpers'

# An event's carousel image: set on its own page from the event dropdown, and shown by carousels in place of its image
class EventCarouselImageTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include EventImagesHelpers

  # A JPEG of this size, written to a file for uploading
  def image_file(width, height)
    path = File.join(Dir.tmpdir, "carousel-image-#{SecureRandom.hex(4)}.jpg")
    File.binwrite(path, (Vips::Image.black(width, height) + [40, 120, 200]).cast(:uchar).write_to_buffer('.jpg'))
    path
  end

  test 'an event admin sets a carousel image from the event dropdown, and carousels show it while the event page keeps its image' do
    covers_route 'GET /e/:slug/carousel_image'
    covers 'events/carousel-image-in-carousels@fc1395'
    create_event(featured: true)
    event = store_image(@event)
    sign_in @account

    visit "/e/#{@event.slug}/edit"
    assert page.has_field?('event[name]')
    assert page.has_no_field?('event[carousel_image]')

    within('.nav-crumbs') do
      click_button @event.name
      click_on 'Carousel image'
    end
    attach_file 'event[carousel_image]', image_file(1200, 600)
    click_on 'Save'
    assert page.has_content?('The carousel image was saved.')

    event.reload
    assert event.carousel_image
    assert_equal [1200, 600], [event.carousel_image_width_unmagic, event.carousel_image_height_unmagic]
    carousel_src = event.carousel_image.thumb('992x992').url

    visit "/o/#{@organisation.slug}/events"
    assert page.has_css?(".snap-carousel img[data-src='#{carousel_src}']")
    assert page.has_no_css?(".snap-carousel img[data-src='#{event.image.thumb('992x992').url}']")

    visit "/e/#{@event.slug}"
    assert page.has_css?("#event-image[data-src='#{event.image.url}']")
  end

  test "only the event's admins can set its carousel image" do
    covers_route 'POST /e/:slug/carousel_image'
    create_event
    path = image_file(1200, 600)

    sign_in_with_rack FactoryBot.create(:account)
    post "/e/#{@event.slug}/carousel_image", event: { carousel_image: Rack::Test::UploadedFile.new(path, 'image/jpeg') }
    assert_nil Event.find(@event.id).carousel_image_uid

    sign_in_with_rack @account
    post "/e/#{@event.slug}/carousel_image", event: { carousel_image: Rack::Test::UploadedFile.new(path, 'image/jpeg') }
    assert last_response.redirect?
    assert Event.find(@event.id).carousel_image_uid
  end

  test 'the carousel page sets only the carousel image' do
    create_event(name: 'Before')
    sign_in_with_rack @account
    post "/e/#{@event.slug}/carousel_image", event: { name: 'After', carousel_image: Rack::Test::UploadedFile.new(image_file(1200, 600), 'image/jpeg') }
    assert last_response.redirect?
    event = Event.find(@event.id)
    assert event.carousel_image_uid
    assert_equal 'Before', event.name
  end

  test 'a carousel image must be at least 992px wide and more wide than high' do
    create_event

    @event.carousel_image = File.open(image_file(800, 400))
    refute @event.valid?
    assert_includes @event.errors[:carousel_image], 'must be at least 992px wide'

    @event.carousel_image = File.open(image_file(1000, 1200))
    refute @event.valid?
    assert_includes @event.errors[:carousel_image], 'must be more wide than high'

    @event.carousel_image = File.open(image_file(1200, 400))
    assert @event.valid?, @event.errors.full_messages.join(', ')
  end

  test "a cohost's own image comes before the carousel image in its carousels, and the event image shows without one" do
    covers 'events/cohost-image-before-carousel-image@faf550'
    create_event
    event = store_image(@event)
    assert_equal event.image.url, event.carousel_image_for(nil)[:image].url

    event.update!(carousel_image: File.open(image_file(1200, 600)))
    shown = event.carousel_image_for(nil)
    assert_equal event.carousel_image.url, shown[:image].url
    assert_equal [1200, 600], shown.values_at(:width, :height)

    cohost = FactoryBot.create(:organisation)
    cohostship = event.cohostships.create!(organisation: cohost)
    assert_equal event.carousel_image.url, event.carousel_image_for(cohost)[:image].url
    cohostship = store_image(cohostship)
    shown = Event.find(event.id).carousel_image_for(cohost)
    assert_equal cohostship, shown[:cohostship]
    assert_equal cohostship.image.url, shown[:image].url
  end
end
