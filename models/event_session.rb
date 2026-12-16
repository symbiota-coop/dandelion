class EventSession
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  include WhenDetails

  field :start_time, type: Time
  field :end_time, type: Time

  belongs_to_without_parent_validation :event

  validates_presence_of :start_time
  validates_presence_of :end_time

  before_validation do
    errors.add(:start_time, I18n.t('models.event_session.start_time_must_be_after_event_start_time')) if event && start_time && start_time < event.start_time
    errors.add(:end_time, I18n.t('models.event_session.end_time_must_be_before_event_end_time')) if event && end_time && end_time > event.end_time
    errors.add(:end_time, I18n.t('models.event_session.end_time_must_be_after_the_start_time')) if end_time && start_time && end_time <= start_time
  end

  def name
    "#{event.name}, session #{session_number}/#{total_sessions}"
  end

  def location
    event.location
  end

  def slug
    event.slug
  end

  def session_number
    event.event_sessions.and(:start_time.lte => start_time).count
  end

  def total_sessions
    event.event_sessions.count
  end

  def time_zone
    event.time_zone
  end

  def time_zone_or_default
    event.time_zone_or_default
  end

  def ical(order: nil)
    event_session = self
    cal = Icalendar::Calendar.new
    cal.append_custom_property('METHOD', 'REQUEST') if order
    start_date, end_date = own_zone_dates
    same_day = start_date == end_date
    cal.event do |e|
      e.summary = same_day ? event_session.name : "#{event_session.name} starts"
      e.dtstart = same_day ? event_session.start_time.utc.strftime('%Y%m%dT%H%M%SZ') : Icalendar::Values::Date.new(start_date)
      e.dtend = same_day ? event_session.end_time.utc.strftime('%Y%m%dT%H%M%SZ') : nil
      e.transp = same_day ? 'OPAQUE' : 'TRANSPARENT'
      e.location = event.location
      e.description = order ? %(#{ENV['BASE_URI']}/orders/#{order.public_id}) : %(#{ENV['BASE_URI']}/e/#{event.slug})
      e.organizer = event.email
      e.uid = event_session.id.to_s
      if order
        e.status = 'CONFIRMED'
        e.attendee = Icalendar::Values::CalAddress.new(
          "mailto:#{order.account.email}",
          cn: order.account.email,
          role: 'REQ-PARTICIPANT',
          partstat: 'ACCEPTED',
          cutype: 'INDIVIDUAL'
        )
      end
    end
    cal
  end
end
