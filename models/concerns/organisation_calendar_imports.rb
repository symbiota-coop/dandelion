require 'faraday/follow_redirects'
require 'nokogiri'

module OrganisationCalendarImports
  extend ActiveSupport::Concern

  class ConfigurationError < StandardError; end

  LUMA_PAGE_HOSTS = %w[luma.com lu.ma].freeze
  LUMA_FEED_HOSTS = %w[api.luma.com api2.luma.com].freeze
  # Luma's own image hosts, the only ones a cover image is fetched from: og.luma.com until July 2026, then its CDN
  LUMA_IMAGE_HOSTS = %w[og.luma.com images.lumacdn.com].freeze
  ALLOWED_FEED_HOSTS = [
    *LUMA_FEED_HOSTS,
    'calendar.google.com',
    'www.google.com',
    'outlook.office365.com',
    'outlook.live.com',
    'calendars.icloud.com'
  ].freeze
  # Luma's og:image uses this segment; we bump dimensions for a sharper stored cover.
  LUMA_OG_CDN_DIMENSIONS_DEFAULT = 'width=800,height=420'.freeze
  LUMA_OG_CDN_DIMENSIONS_IMPORT = 'width=1200,height=630'.freeze
  # In-person: strip "Address:" … + "Hosted by …". Online: keep "Get up-to-date information at: …", strip only trailing "Hosted by …".
  LUMA_DESCRIPTION_ADDRESS_FOOTER = /\n{1,2}Address:\s*\r?\n[\s\S]*?\r?\nHosted by .+$/m
  LUMA_DESCRIPTION_HOSTED_BY_AFTER_ONLINE_LINK = /\n{1,2}Hosted by .+$/m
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

  def sync_calendar_imports # rubocop:disable Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity -- came in over the limit: split it rather than add to it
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

  def upsert_calendar_import_event(ical_event, feed_url:) # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity -- came in over the limit: split it rather than add to it
    start_time = property_time(ical_event.dtstart)
    summary = property_text(ical_event.summary)

    luma_calendar_feed = begin
      uri = URI.parse(feed_url)
      LUMA_FEED_HOSTS.any? { |host| uri.host.to_s.casecmp(host).zero? }
    rescue URI::InvalidURIError
      false
    end

    url = property_text(ical_event.url)
    location_text = property_text(ical_event.location)
    description_text = property_text(ical_event.description)
    uid = property_text(ical_event.uid)
    uid = nil if uid.blank?

    # Only http(s): the edit page links to it, so a javascript: URL from the feed would run there
    source_url = url if HttpUrl.valid?(url)
    source_url ||= location_text if luma_event_page_url?(location_text)
    # In-person Luma events often omit URL and put the venue in LOCATION; UID still points at the event page.
    if luma_calendar_feed && source_url.blank?
      from_uid = luma_event_url_from_uid(uid)
      source_url = from_uid if from_uid.present?
    end

    event = find_existing_imported_event(feed_url: feed_url, uid: uid, source_url: source_url, summary: summary, start_time: start_time)
    return unpublish_cancelled_imported_event(event) if property_text(ical_event.status).to_s.casecmp('CANCELLED').zero?

    mark_present_imported(event) if event&.persisted?

    return :skipped unless start_time
    return :skipped if start_time < 1.day.ago
    return :skipped if summary.blank?

    end_time = property_time(ical_event.dtend)
    end_time ||= start_time + 1.hour
    end_time = start_time + 1.hour if end_time <= start_time

    event ||= events.new

    event_was_new = event.new_record?
    sync_account = account || admins.first

    event.organisation = self
    event.account ||= sync_account
    event.last_saved_by = sync_account
    event.prevent_notifications = true if @initial_calendar_import

    previous_theme_color = event.theme_color

    location_text_is_http_url = location_text.present? && HttpUrl.valid?(location_text.strip)

    # Luma often puts the public event URL in LOCATION when the street address is gated ("Register to
    # see address"); GEO still reflects the real venue. Keep GEO as the event's coordinates, and label it with the
    # city they're in. Without GEO, URL-only LOCATION means online.
    import_coordinates = nil
    import_location = if luma_calendar_feed && location_text_is_http_url
                        if (lat_lon = luma_ical_geo_lat_lon(ical_event))
                          import_coordinates = lat_lon.reverse
                          luma_location_label(event, import_coordinates)
                        else
                          'Online'
                        end
                      else
                        location_text.present? ? location_text : 'Online'
                      end

    import_description =
      if luma_calendar_feed && description_text.present?
        text = description_text.to_s.sub(LUMA_DESCRIPTION_ADDRESS_FOOTER, '')
        text = text.sub(LUMA_DESCRIPTION_HOSTED_BY_AFTER_ONLINE_LINK, '')
        text.strip
      else
        description_text
      end

    {
      name: summary,
      description: import_description,
      location: import_location,
      start_time: start_time,
      end_time: end_time,
      purchase_url: (source_url if source_url && HttpUrl.valid?(source_url)),
      calendar_import_feed_url: feed_url,
      calendar_import_uid: uid,
      calendar_import_source_url: source_url,
      currency: currency
    }.each do |field, value|
      event.send("#{field}=", value)
    end
    if import_coordinates
      event.coordinates = import_coordinates
      event.coordinates_known = true
    end

    if event.image.blank? && source_url && luma_event_page_url?(source_url)
      begin
        response = (@luma_og_html_faraday ||= Faraday.new(request: { open_timeout: FETCH_OPEN_TIMEOUT, timeout: FETCH_TIMEOUT }) do |f|
          f.response :follow_redirects, limit: 5, callback: lambda { |_response_env, new_request_env|
            raise OrganisationCalendarImports::ConfigurationError, I18n.t('models.organisation_calendar_imports.unexpected_redirect_host') unless luma_event_page_url?(new_request_env[:url].to_s)
          }
          f.adapter Faraday.default_adapter
        end).get(source_url) do |req|
          req.headers['Accept'] = 'text/html,application/xhtml+xml'
        end
        if response.success?
          doc = Nokogiri::HTML(response.body.to_s)
          candidates = doc.css('meta[property="og:image"], meta[property="og:image:secure_url"]')
                          .filter_map { |n| n['content']&.strip }
                          .reject(&:blank?)
                          .uniq
          luma_composite = candidates.find do |candidate|
            LUMA_IMAGE_HOSTS.include?(URI.parse(candidate).host.to_s.downcase)
          rescue URI::InvalidURIError
            false
          end
          # Only fetch Luma's own CDN — avoids SSRF via arbitrary og:image URLs.
          if luma_composite.present?
            og_url = luma_composite.gsub(LUMA_OG_CDN_DIMENSIONS_DEFAULT, LUMA_OG_CDN_DIMENSIONS_IMPORT)
            event.image_url = og_url
          end
        end
      rescue StandardError, Dragonfly::Shell::CommandFailed # rubocop:disable Dandelion/SwallowedError -- an event's image is optional: one that can't be fetched or read mustn't stop its import, and a calendar's broken image would report on every sync
        nil
      end
    end

    if event.image.present? && event.image_changed?
      begin
        path = event.image.path
        if path && File.exist?(path)
          # The top-left pixel, as RGB whatever the image's colour space
          pixel = Vips::Image.new_from_file(path).colourspace(:srgb).getpoint(0, 0).first(3)
          event.theme_color = format('#%02X%02X%02X', *pixel.map(&:round))
        end
      rescue Vips::Error
        nil
      end
    end

    # Dragonfly sets image in before_save; Mongoid changed? stays false until then, so require image_changed?
    return :skipped unless event.new_record? || event.changed? || event.image_changed?

    event.calendar_import_last_synced_at = Time.now
    begin
      event.save!
    rescue Mongoid::Errors::Validations
      raise unless event.errors[:image].present?

      event.image = nil
      event.theme_color = previous_theme_color
      event.save!
    end
    mark_present_imported(event)
    event_was_new ? :created : :updated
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

  # Returns [lat, lon] or nil (iCal GEO is latitude;longitude).
  def luma_ical_geo_lat_lon(ical_event)
    return unless ical_event.respond_to?(:geo)

    geo = unwrap_property(ical_event.geo)
    return if geo.blank?

    coords = geo.is_a?(Array) ? geo : Array(geo)
    return if coords.size < 2

    lat = coords[0].to_f
    lon = coords[1].to_f
    return unless lat.abs <= 90 && lon.abs <= 180 && !(lat.zero? && lon.zero?)

    [lat, lon]
  end

  # The city a gated Luma venue is in, from Google's reverse geocoding, or "In person". Looked up only when GEO has
  # moved, so each sync doesn't look it up again
  def luma_location_label(event, coordinates)
    return event.location if event.persisted? && event.coordinates == coordinates && event.location.present? && event.location != 'Online'

    city = Geocoder.search(coordinates.reverse).first&.city
    city.present? ? city : 'In person'
  rescue StandardError => e
    ErrorReporting.capture_exception(e)
    'In person'
  end

  # evt-xxx@events.lu.ma -> https://luma.com/event/evt-xxx (resolves to the public slug URL)
  def luma_event_url_from_uid(uid)
    return if uid.blank?

    m = /\A(evt-[a-zA-Z0-9]+)@events\.lu\.ma\z/i.match(uid.to_s.strip)
    return unless m

    "https://luma.com/event/#{m[1]}"
  end

  def luma_event_page_url?(url)
    return false unless (uri = HttpUrl.parse(url))

    host = uri.host.downcase.delete_prefix('www.')
    return false unless LUMA_PAGE_HOSTS.include?(host)

    return true if host == 'lu.ma'

    path = uri.path.to_s
    return true if path.include?('/event/')

    # https://luma.com/2j1ninpb (short slug; 307s like /event/evt-…)
    segments = path.split('/').reject(&:blank?)
    return false unless segments.length == 1

    seg = segments.first.downcase
    seg.match?(/\A[a-z0-9-]+\z/i)
  end
end
