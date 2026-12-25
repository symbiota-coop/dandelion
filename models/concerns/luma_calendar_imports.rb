require 'faraday/follow_redirects'
require 'nokogiri'

# What organisations' calendar imports (OrganisationCalendarImports) do differently for Luma: finding an event's page
# and the cover image on it, labelling venues hidden until people register, and cleaning descriptions
module LumaCalendarImports
  extend ActiveSupport::Concern

  LUMA_PAGE_HOSTS = %w[luma.com lu.ma].freeze
  LUMA_FEED_HOSTS = %w[api.luma.com api2.luma.com].freeze
  # Luma's own image hosts, the only ones a cover image is fetched from: og.luma.com until July 2026, then its CDN
  LUMA_IMAGE_HOSTS = %w[og.luma.com images.lumacdn.com].freeze
  # Luma's og:image uses this segment; we bump dimensions for a sharper stored cover.
  LUMA_OG_CDN_DIMENSIONS_DEFAULT = 'width=800,height=420'.freeze
  LUMA_OG_CDN_DIMENSIONS_IMPORT = 'width=1200,height=630'.freeze
  # In-person: strip "Address:" … + "Hosted by …". Online: keep "Get up-to-date information at: …", strip only trailing "Hosted by …".
  LUMA_DESCRIPTION_ADDRESS_FOOTER = /\n{1,2}Address:\s*\r?\n[\s\S]*?\r?\nHosted by .+$/m
  LUMA_DESCRIPTION_HOSTED_BY_AFTER_ONLINE_LINK = /\n{1,2}Hosted by .+$/m

  private

  def luma_calendar_feed?(feed_url)
    host = URI.parse(feed_url).host.to_s
    LUMA_FEED_HOSTS.any? { |luma_host| host.casecmp(luma_host).zero? }
  rescue URI::InvalidURIError
    false
  end

  def clean_luma_description(description)
    return description if description.blank?

    description.sub(LUMA_DESCRIPTION_ADDRESS_FOOTER, '').sub(LUMA_DESCRIPTION_HOSTED_BY_AFTER_ONLINE_LINK, '').strip
  end

  # Luma often puts the public event URL in LOCATION when the street address is gated ("Register to
  # see address"); GEO still reflects the real venue. Keep GEO as the event's coordinates, and label it with the
  # city they're in. Without GEO, URL-only LOCATION means online.
  # Returns [location, coordinates], with nil coordinates when online
  def luma_gated_venue(event, ical_event)
    return ['Online', nil] unless (lat_lon = luma_ical_geo_lat_lon(ical_event))

    coordinates = lat_lon.reverse
    [luma_location_label(event, coordinates), coordinates]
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

  def assign_luma_cover_image(event, page_url)
    image_url = luma_cover_image_url(page_url)
    event.image_url = image_url if image_url
  rescue StandardError, Dragonfly::Shell::CommandFailed # rubocop:disable Dandelion/SwallowedError -- an event's image is optional: one that can't be fetched or read mustn't stop its import, and a calendar's broken image would report on every sync
    nil
  end

  # The og:image of a Luma event page, at the size we store
  def luma_cover_image_url(page_url)
    response = luma_page_connection.get(page_url) do |req|
      req.headers['Accept'] = 'text/html,application/xhtml+xml'
    end
    return unless response.success?

    candidates = Nokogiri::HTML(response.body.to_s)
                         .css('meta[property="og:image"], meta[property="og:image:secure_url"]')
                         .filter_map { |n| n['content']&.strip }
    # Only fetch Luma's own CDN — avoids SSRF via arbitrary og:image URLs.
    candidates.find { |candidate| luma_image_url?(candidate) }&.gsub(LUMA_OG_CDN_DIMENSIONS_DEFAULT, LUMA_OG_CDN_DIMENSIONS_IMPORT)
  end

  # Follows redirects (/event/evt-… goes to the event's short URL), but only to other Luma event pages
  def luma_page_connection
    @luma_page_connection ||= Faraday.new(request: { open_timeout: OrganisationCalendarImports::FETCH_OPEN_TIMEOUT, timeout: OrganisationCalendarImports::FETCH_TIMEOUT }) do |f|
      f.response :follow_redirects, limit: 5, callback: lambda { |_response_env, new_request_env|
        raise OrganisationCalendarImports::ConfigurationError, I18n.t('models.organisation_calendar_imports.unexpected_redirect_host') unless luma_event_page_url?(new_request_env[:url].to_s)
      }
      f.adapter Faraday.default_adapter
    end
  end

  def luma_image_url?(url)
    LUMA_IMAGE_HOSTS.include?(URI.parse(url).host.to_s.downcase)
  rescue URI::InvalidURIError
    false
  end
end
