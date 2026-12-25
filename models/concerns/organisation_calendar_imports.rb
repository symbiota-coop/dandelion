module OrganisationCalendarImports
  extend ActiveSupport::Concern
  include LumaCalendarImports

  class ConfigurationError < StandardError; end

  ALLOWED_FEED_HOSTS = [
    *LumaCalendarImports::LUMA_FEED_HOSTS,
    'calendar.google.com',
    'www.google.com',
    'outlook.office365.com',
    'outlook.live.com',
    'calendars.icloud.com'
  ].freeze
  # Seconds to connect to, and then to wait on, a feed or Luma page, so a slow one can't stall the hourly sync (the
  # adapter's defaults are a minute each)
  FETCH_OPEN_TIMEOUT = 10
  FETCH_TIMEOUT = 30

  class_methods do
    def normalize_feed_url(feed_url)
      raise OrganisationCalendarImports::ConfigurationError, I18n.t('models.organisation_calendar_imports.add_url_first') if feed_url.blank?

      uri = URI.parse(feed_url)
      raise OrganisationCalendarImports::ConfigurationError, I18n.t('models.organisation_calendar_imports.url_needs_host') if uri.host.blank?

      case uri.scheme&.downcase
      when 'http', 'https'
        # keep scheme
      when 'webcal'
        uri.scheme = 'https'
      else
        raise OrganisationCalendarImports::ConfigurationError, I18n.t('models.organisation_calendar_imports.url_bad_scheme')
      end

      host = uri.host.to_s.downcase
      raise OrganisationCalendarImports::ConfigurationError, I18n.t('models.organisation_calendar_imports.host_not_allowed', hosts: OrganisationCalendarImports::ALLOWED_FEED_HOSTS.join(', ')) unless OrganisationCalendarImports::ALLOWED_FEED_HOSTS.include?(host)

      uri.to_s
    rescue URI::InvalidURIError
      raise OrganisationCalendarImports::ConfigurationError, I18n.t('models.organisation_calendar_imports.url_invalid')
    end

    # X-WR-CALNAME (common) or RFC 7986 NAME (ip_name in icalendar).
    def calendar_name_from_parsed_calendars(calendars)
      Array(calendars).each do |cal|
        raw = cal.x_wr_calname&.first
        name = unwrap_ical_calendar_property_value(raw)
        return name if name.present?
      end
      Array(calendars).each do |cal|
        next unless cal.respond_to?(:ip_name)

        raw = cal.ip_name
        raw = raw.first if raw.is_a?(Array)
        name = unwrap_ical_calendar_property_value(raw)
        return name if name.present?
      end
      nil
    end

    def unwrap_ical_calendar_property_value(value)
      return if value.nil?

      value = value.value if value.respond_to?(:value)
      stripped = value.to_s.strip
      stripped if stripped.present?
    end

    def valid_calendar_body?(body)
      text = body.to_s
      text.match?(/BEGIN:VCALENDAR\b/i) && text.match?(/END:VCALENDAR\b/i)
    end
  end

  def calendar_import_urls_a
    calendar_import_urls ? calendar_import_urls.split("\n").map(&:strip).reject(&:blank?) : []
  end

  def calendar_import_feeds_in_url_order
    names = (calendar_import_feed_calendar_names || {}).stringify_keys
    seen = {}
    calendar_import_urls_a.filter_map do |line|
      url = Organisation.normalize_feed_url(line)
      next if seen[url]

      seen[url] = true
      n = names[url]
      [url, n] if n.present?
    rescue OrganisationCalendarImports::ConfigurationError
      nil
    end
  end

  def sync_calendar_imports
    names_by_feed = (calendar_import_feed_calendar_names || {}).stringify_keys
    normalized_feed_urls = calendar_import_urls_a.filter_map do |u|
      Organisation.normalize_feed_url(u)
    rescue OrganisationCalendarImports::ConfigurationError
      nil
    end

    # A feed listed twice (say once as webcal://) is read once: a second read would only find its events again
    feed_urls = calendar_import_urls_a.uniq do |u|
      Organisation.normalize_feed_url(u)
    rescue OrganisationCalendarImports::ConfigurationError
      u
    end
    results = feed_urls.map { |feed_url| sync_calendar_import_feed(feed_url) }
    errors = results.flat_map do |result|
      [result[:error], *result[:event_errors]].compact.map { |error| "#{result[:feed_url]}: #{error}" }
    end

    results.each do |result|
      next if result[:error].present?
      next if result[:calendar_name].blank?

      names_by_feed[result[:feed_url].to_s] = result[:calendar_name]
    end
    names_by_feed.keep_if { |url, _| normalized_feed_urls.include?(url) }

    set(
      calendar_import_last_synced_at: Time.now,
      calendar_import_last_sync_error: errors.any? ? errors.join("\n") : nil,
      calendar_import_feed_calendar_names: names_by_feed
    )

    {
      created: results.sum { |result| result[:created] || 0 },
      updated: results.sum { |result| result[:updated] || 0 },
      skipped: results.sum { |result| result[:skipped] || 0 },
      failed: results.sum { |result| result[:failed] || 0 },
      removed: results.sum { |result| result[:removed] || 0 },
      feeds: results,
      errors: errors
    }
  end

  private

  def sync_calendar_import_feed(feed_url)
    normalized_feed_url = Organisation.normalize_feed_url(feed_url)

    response = Faraday.get(normalized_feed_url) do |req|
      req.options.open_timeout = FETCH_OPEN_TIMEOUT
      req.options.timeout = FETCH_TIMEOUT
    end
    raise OrganisationCalendarImports::ConfigurationError, I18n.t('models.organisation_calendar_imports.feed_status', status: response.status) unless response.success?
    raise OrganisationCalendarImports::ConfigurationError, I18n.t('models.organisation_calendar_imports.feed_not_vcalendar') unless Organisation.valid_calendar_body?(response.body)

    calendars = Icalendar::Calendar.parse(response.body)
    # A body the parser can't read gives no calendars, which would otherwise remove all the feed's events
    raise OrganisationCalendarImports::ConfigurationError, I18n.t('models.organisation_calendar_imports.feed_unreadable') if calendars.empty?
    calendar_name = Organisation.calendar_name_from_parsed_calendars(calendars)

    @initial_calendar_import = !events.and(calendar_import_feed_url: normalized_feed_url).exists?

    created = 0
    updated = 0
    skipped = 0
    event_errors = []
    @present_import_event_ids = Set.new

    calendars.flat_map(&:events).each do |ical_event|
      case upsert_calendar_import_event(ical_event, feed_url: normalized_feed_url)
      when :created
        created += 1
      when :updated
        updated += 1
      else
        skipped += 1
      end
    rescue Mongoid::Errors::Validations => e
      # One event that can't be saved (e.g. the same event in another of the organisation's feeds, as an organisation
      # can't have two events with the same title and start) is reported and skipped, so the rest of the feed still syncs
      event_errors << calendar_import_event_error(e.document)
    end

    removed = destroy_absent_imported_events(normalized_feed_url)

    { created: created, updated: updated, skipped: skipped, failed: event_errors.count, removed: removed, event_errors: event_errors,
      feed_url: normalized_feed_url, calendar_name: calendar_name }
  rescue StandardError => e
    ErrorReporting.capture_exception(e, context: { organisation_id: id.to_s, calendar_import_url: feed_url }) unless e.is_a?(OrganisationCalendarImports::ConfigurationError)
    { error: e.message, feed_url: feed_url }
  end

  # Creates, updates or removes the event a feed's iCal event stands for, returning :created, :updated or :skipped
  def upsert_calendar_import_event(ical_event, feed_url:)
    start_time = property_time(ical_event.dtstart)
    summary = property_text(ical_event.summary)
    uid = property_text(ical_event.uid)
    uid = nil if uid.blank?
    source_url = calendar_import_source_url(ical_event, uid: uid, feed_url: feed_url)

    # A cancelled event is removed, and one still in the feed kept, even if it's one that would be skipped below
    event = find_existing_imported_event(feed_url: feed_url, uid: uid, source_url: source_url, summary: summary, start_time: start_time)
    return unpublish_cancelled_imported_event(event) if property_text(ical_event.status).to_s.casecmp('CANCELLED').zero?

    mark_present_imported(event) if event&.persisted?

    return :skipped unless start_time
    return :skipped if start_time < 1.day.ago
    return :skipped if summary.blank?

    event ||= events.new
    event_was_new = event.new_record?
    previous_theme_color = event.theme_color

    assign_imported_event_ownership(event)
    assign_imported_event_details(event, ical_event, name: summary, start_time: start_time, uid: uid, source_url: source_url, feed_url: feed_url)
    assign_luma_cover_image(event, source_url) if event.image.blank? && luma_event_page_url?(source_url)
    assign_theme_color_from_image(event) if event.image.present? && event.image_changed?

    # Dragonfly sets image in before_save; Mongoid changed? stays false until then, so require image_changed?
    return :skipped unless event.new_record? || event.changed? || event.image_changed?

    save_imported_event(event, previous_theme_color: previous_theme_color)
    mark_present_imported(event)
    event_was_new ? :created : :updated
  end

  # The page the event came from: its URL, or a Luma event page given in its LOCATION or, in Luma's feeds, by its UID
  def calendar_import_source_url(ical_event, uid:, feed_url:)
    url = property_text(ical_event.url)
    # Only http(s): the edit page links to it, so a javascript: URL from the feed would run there
    return url if HttpUrl.valid?(url)

    location_text = property_text(ical_event.location)
    return location_text if luma_event_page_url?(location_text)

    # In-person Luma events often omit URL and put the venue in LOCATION; UID still points at the event page.
    luma_event_url_from_uid(uid) if luma_calendar_feed?(feed_url)
  end

  def assign_imported_event_ownership(event)
    sync_account = account || admins.first

    event.organisation = self
    event.account ||= sync_account
    event.last_saved_by = sync_account
    event.prevent_notifications = true if @initial_calendar_import
  end

  def assign_imported_event_details(event, ical_event, name:, start_time:, uid:, source_url:, feed_url:)
    from_luma = luma_calendar_feed?(feed_url)
    location = property_text(ical_event.location)
    description = property_text(ical_event.description)
    # Before the event's location and coordinates are set, as the label is looked up again only if they've changed
    location, coordinates = luma_gated_venue(event, ical_event) if from_luma && HttpUrl.valid?(location)

    {
      name: name,
      description: from_luma ? clean_luma_description(description) : description,
      location: location.present? ? location : 'Online',
      start_time: start_time,
      end_time: calendar_import_end_time(ical_event, start_time),
      purchase_url: source_url,
      calendar_import_feed_url: feed_url,
      calendar_import_uid: uid,
      calendar_import_source_url: source_url,
      currency: currency
    }.each do |field, value|
      event.send("#{field}=", value)
    end
    return unless coordinates

    event.coordinates = coordinates
    event.coordinates_known = true
  end

  # An hour after the start, if the feed gives no end or one that isn't after it
  def calendar_import_end_time(ical_event, start_time)
    end_time = property_time(ical_event.dtend)
    end_time && end_time > start_time ? end_time : start_time + 1.hour
  end

  def assign_theme_color_from_image(event)
    path = event.image.path
    return unless path && File.exist?(path)

    # The top-left pixel, as RGB whatever the image's colour space
    pixel = Vips::Image.new_from_file(path).colourspace(:srgb).getpoint(0, 0).first(3)
    event.theme_color = format('#%02X%02X%02X', *pixel.map(&:round))
  rescue Vips::Error
    nil
  rescue StandardError => e
    # The event imports without a colour from its image, rather than stopping its feed's sync
    ErrorReporting.capture_exception(e, context: { organisation_id: id.to_s, calendar_import_uid: event.calendar_import_uid })
    nil
  end

  # Saves the event, without its new image and the colour from it if the image is what's refused
  def save_imported_event(event, previous_theme_color:)
    event.calendar_import_last_synced_at = Time.now
    event.save!
  rescue Mongoid::Errors::Validations
    raise unless event.errors[:image].present?

    event.image = nil
    event.theme_color = previous_theme_color
    event.save!
  end

  def calendar_import_event_error(event)
    start = event.start_time&.in_time_zone(time_zone || ENV['DEFAULT_TIME_ZONE'])&.then { |time| I18n.l(time, format: '%-d %b %Y %H:%M') }
    errors = event.errors.full_messages.to_sentence
    if start && event.name
      I18n.t('models.organisation_calendar_imports.event_error_with_start', name: event.name, start: start, errors: errors)
    elsif start
      # An event with no name is named by its start
      I18n.t('models.organisation_calendar_imports.event_error', name: start, errors: errors)
    else
      I18n.t('models.organisation_calendar_imports.event_error', name: event.name, errors: errors)
    end
  end

  def mark_present_imported(event)
    @present_import_event_ids.add(event.id) if event&.id
  end

  def destroy_absent_imported_events(normalized_feed_url)
    scope = events.and(calendar_import_feed_url: normalized_feed_url)
    keep = @present_import_event_ids.to_a
    to_destroy = keep.empty? ? scope : scope.and(:id.nin => keep)
    count = to_destroy.count
    to_destroy.each(&:destroy)
    count
  end

  def find_existing_imported_event(feed_url:, uid:, source_url:, summary:, start_time:)
    event = events.find_by(calendar_import_feed_url: feed_url, calendar_import_uid: uid) if uid
    event ||= events.find_by(calendar_import_feed_url: feed_url, calendar_import_source_url: source_url) if source_url
    event ||= events.find_by(calendar_import_feed_url: feed_url, name: summary, start_time: start_time) if summary.present? && start_time
    event
  end

  def unpublish_cancelled_imported_event(event)
    return :skipped unless event

    event.destroy
    :updated
  end

  def unwrap_property(property)
    property.respond_to?(:value) ? property.value : property
  end

  def property_text(property)
    unwrap_property(property)&.to_s&.strip
  end

  def property_time(property)
    return unless (value = unwrap_property(property))

    case value
    when Time
      value
    when DateTime
      # A time with neither Z nor a TZID is floating (RFC 5545): the same clock time wherever it's read, so it's taken
      # in the organisation's time zone, as dates are. icalendar gives it as UTC. One with a TZID has its zone's offset
      if floating_time?(property)
        calendar_import_time_zone.local(value.year, value.month, value.day, value.hour, value.min, value.sec)
      else
        Time.at(value.to_f).utc
      end
    when Date
      calendar_import_time_zone.parse(value.to_s)
    when ->(v) { v.respond_to?(:to_datetime) }
      Time.at(value.to_datetime.to_f).utc
    when ->(v) { v.respond_to?(:to_time) }
      value.to_time
    end
  end

  def floating_time?(property)
    !(property.respond_to?(:ical_params) && property.ical_params['tzid'].present?)
  end

  def calendar_import_time_zone
    Time.find_zone!(time_zone || ENV['DEFAULT_TIME_ZONE'])
  end
end
