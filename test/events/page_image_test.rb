require_relative '../test_config'
require_relative '../helpers/event_images_helpers'

# An event's page image: revealed by a link under the image field of the event form, and shown on the event page in
# place of its image, which listings, carousels and link previews keep showing
class EventPageImageTest < ActiveSupport::TestCase
  include Capybara::DSL
  include EventImagesHelpers

  # A JPEG of this size, written to a file for uploading
  def image_file(width, height)
    path = File.join(Dir.tmpdir, "page-image-#{SecureRandom.hex(4)}.jpg")
    File.binwrite(path, (Vips::Image.black(width, height) + [40, 120, 200]).cast(:uchar).write_to_buffer('.jpg'))
    path
  end

  test 'an event admin reveals the page image field in the event form, and only the event page shows the image' do
    covers 'events/page-image-on-event-page@79bece'
    create_event(prices: [0], featured: true)
    event = store_image(@event)
    sign_in @account

    visit "/e/#{@event.slug}/edit"
    assert page.has_field?('event[name]')
    assert page.has_no_field?('event[page_image]')
    click_on 'Show an alternative image on the event page'
    attach_file 'event[page_image]', image_file(1200, 400)
    click_button 'Update event'
    assert page.has_content?('The event was saved')

    event.reload
    assert event.page_image
    assert_equal [1200, 400], [event.page_image_width_unmagic, event.page_image_height_unmagic]

    visit "/e/#{@event.slug}"
    assert page.has_css?("#event-image[data-src='#{event.page_image.url}']")
    assert page.has_no_css?("#event-image[data-src='#{event.image.url}']")
    assert_includes page.find('meta[property="og:image"]', visible: false)[:content], event.image.encode('jpg', '-quality 90').thumb('1200x630').url

    visit "/o/#{@organisation.slug}/events"
    assert page.has_css?(".snap-carousel img[data-src='#{event.image.thumb('992x992').url}']")
    assert page.has_no_css?(".snap-carousel img[data-src='#{event.page_image.thumb('992x992').url}']")

    # Once set, the form shows it without the link
    visit "/e/#{@event.slug}/edit"
    assert page.has_field?('event[page_image]')
    assert page.has_no_link?('Show an alternative image on the event page')
  end

  test 'a page image must be at least 992px wide and more wide than high' do
    create_event

    @event.page_image = File.open(image_file(800, 400))
    refute @event.valid?
    assert_includes @event.errors[:page_image], 'must be at least 992px wide'

    @event.page_image = File.open(image_file(1000, 1200))
    refute @event.valid?
    assert_includes @event.errors[:page_image], 'must be more wide than high'

    @event.page_image = File.open(image_file(1200, 400))
    assert @event.valid?, @event.errors.full_messages.join(', ')
  end

  test "a cohost's own image comes before the page image on its view of the page, and the event image shows without one" do
    covers 'events/cohost-image-before-page-image@225e35'
    create_event
    event = store_image(@event)
    assert_equal event.image.url, event.page_image_for(nil)[:image].url

    event.update!(page_image: File.open(image_file(1200, 600)))
    shown = event.page_image_for(nil)
    assert_equal event.page_image.url, shown[:image].url
    assert_equal [1200, 600], shown.values_at(:width, :height)

    cohost = FactoryBot.create(:organisation)
    cohostship = event.cohostships.create!(organisation: cohost)
    assert_equal event.page_image.url, event.page_image_for(cohost)[:image].url
    cohostship = store_image(cohostship)
    assert_equal cohostship.image.url, Event.find(event.id).page_image_for(cohost)[:image].url
  end
end
