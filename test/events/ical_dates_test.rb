require_relative '../test_config'

# The dates in iCal feeds and attachments, which are cached for, or sent to, people in other zones: whether an event
# lasts one day, and the date of its all-day entry if not, are in the event's own zone, whoever fetches them
class EventIcalDatesTest < ActiveSupport::TestCase
  include Rack::Test::Methods

  # From 11pm to 1am in Stockholm, so over two days there, but one (5pm to 7pm) in New York
  def create_overnight_event
    start = Time.find_zone('Europe/Stockholm').local(Time.now.year + 1, 1, 15, 23)
    create_event(name: 'Overnight event', start_time: start, end_time: start + 2.hours)
    @event.set(time_zone: 'Europe/Stockholm')
    @event.reload
    assert_equal start.in_time_zone('America/New_York').to_date, (start + 2.hours).in_time_zone('America/New_York').to_date
    @event
  end

  def assert_all_day_start(calendar, event)
    entry = calendar.events.detect { |e| e.uid.to_s == event.id.to_s }
    assert_equal 'Overnight event starts', entry.summary.to_s
    assert_equal Date.new(Time.now.year + 1, 1, 15), entry.dtstart.to_date
    assert_kind_of Icalendar::Values::Date, entry.dtstart
  end

  test "an organisation's feed gives an event's dates in its own zone, for a viewer in another" do
    covers_route 'GET /o/:slug/events'
    create_overnight_event

    sign_in_with_rack(account_in('America/New_York'))
    get "/o/#{@organisation.slug}/events.ics"
    assert_equal 200, last_response.status
    assert_all_day_start(Icalendar::Calendar.parse(last_response.body).sole, @event)
  end

  test "an event's calendar attachment gives its dates in its own zone, whatever zone it's made in" do
    create_overnight_event
    calendar = Time.use_zone('America/New_York') { Icalendar::Calendar.parse(@event.ical.to_ical).sole }
    assert_all_day_start(calendar, @event)
  end
end
