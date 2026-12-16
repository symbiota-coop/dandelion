require_relative '../test_config'

# The times on event cards, which cp caches for every viewer: an online event's are shown in the viewer's zone (their
# account's, or the browser's), and an in-person event's in its own, whoever loaded the card first
class EventCardTimesTest < ActiveSupport::TestCase
  include Capybara::DSL

  def teardown
    page.driver.browser.page.command('Emulation.setTimezoneOverride', timezoneId: '')
    super
  end

  # Runs the browser in zone, as a viewer there would
  def browse_in(zone)
    page.driver.browser.page.command('Emulation.setTimezoneOverride', timezoneId: zone)
  end

  # An event the organisation's grid shows, which lists only events with an image
  def create_event_with_image(**attrs)
    create_event(**attrs)
    @event.set(has_image: true, image_uid: Dragonfly.app.store(File.binread('app/assets/images/test-event.jpg')), image_width_unmagic: 1920, image_height_unmagic: 1080)
    @event
  end

  # As when_details shows them, in zone
  def when_text(event, zone)
    start_time = event.start_time.in_time_zone(zone)
    end_time = event.end_time.in_time_zone(zone)
    "#{start_time.to_date}, #{start_time.to_fs(:no_double_zeros)} – #{end_time.to_fs(:no_double_zeros)}"
  end

  test "an online event's card shows its times in each viewer's zone, from one cached fragment" do
    start = Time.utc(Time.now.year + 1, 1, 15, 18)
    create_event(location: 'Online', start_time: start, end_time: start + 2.hours)
    assert_equal true, @event.shown_in_viewers_zone?

    browse_in('Asia/Tokyo')
    visit "/o/#{@organisation.slug}/events"
    assert page.has_content?(when_text(@event, 'Asia/Tokyo'))
    assert_equal 1, Fragment.and(event: @event).count

    browse_in('America/New_York')
    visit "/o/#{@organisation.slug}/events"
    assert page.has_content?(when_text(@event, 'America/New_York'))
    assert page.has_no_content?(when_text(@event, 'Asia/Tokyo'))
    assert_equal 1, Fragment.and(event: @event).count
  end

  test "an online event's card shows its times in a signed-in viewer's account zone, not the browser's" do
    start = Time.utc(Time.now.year + 1, 1, 15, 18)
    create_event(location: 'Online', start_time: start, end_time: start + 2.hours)

    sign_in(account_in('Asia/Tokyo'))
    browse_in('America/New_York')
    visit "/o/#{@organisation.slug}/events"
    assert page.has_content?(when_text(@event, 'Asia/Tokyo'))
    assert page.has_no_content?(when_text(@event, 'America/New_York'))
  end

  test "an online event's card shows its times in the page's language, written in the browser from the cached fragment" do
    start = Time.utc(Time.now.year + 1, 1, 15, 18)
    create_event(location: 'Online', start_time: start, end_time: start + 2.hours)
    account = account_in('Asia/Tokyo')
    account.set(locale: 'de')
    german = I18n.with_locale(:de) { when_text(@event, 'Asia/Tokyo') }
    # Day and month names, and a 24-hour clock with "Uhr" on the hour, where English has ordinals and pm
    assert_match(/\A[A-Z][a-z]+, \d+\. [A-Z][a-zä]+\.? \d{4}, 3 Uhr – 5 Uhr\z/, german)

    sign_in(account)
    visit "/o/#{@organisation.slug}/events"
    assert page.has_content?(german)
    assert page.has_no_css?('[data-local-time]')
  end

  test "an online event's carousel card shows its date and tooltip in the browser's zone" do
    start = Time.utc(Time.now.year + 1, 1, 15, 23, 30)
    create_event_with_image(location: 'Online', start_time: start, end_time: start + 1.hour)
    tokyo_start = start.in_time_zone('Asia/Tokyo')
    assert_not_equal start.to_date, tokyo_start.to_date

    browse_in('Asia/Tokyo')
    visit "/o/#{@organisation.slug}/events?display=grid"
    assert page.has_css?('.badge', text: tokyo_start.to_date.to_fs(:no_year))
    tooltip = find('.badge + span.d-none', visible: false)
    # Browsers name few zones in English (Tokyo's is GMT+9), so the tooltip gives the offset alone
    assert_equal "#{when_text(@event, 'Asia/Tokyo')} (UTC +09:00)", tooltip.text(:all)
  end

  test "an in-person event's carousel card shows its date in its own zone, whoever loads it first" do
    start = Time.find_zone('Europe/Stockholm').local(Time.now.year + 1, 1, 16, 0, 30)
    create_event_with_image(start_time: start, end_time: start + 1.hour)
    @event.set(time_zone: 'Europe/Stockholm')
    assert_equal false, @event.reload.shown_in_viewers_zone?
    # A day earlier in New York
    assert_not_equal start.to_date, start.in_time_zone('America/New_York').to_date

    sign_in(account_in('America/New_York'))
    browse_in('America/New_York')
    visit "/o/#{@organisation.slug}/events?display=grid"
    assert page.has_css?('.badge', text: start.to_date.to_fs(:no_year))
    assert_equal "#{when_text(@event, 'Europe/Stockholm')} CET (UTC +01:00)", find('.badge + span.d-none', visible: false).text(:all)
  end
end
