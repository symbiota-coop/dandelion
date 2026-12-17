Dandelion::App.helpers do
  def concise_when_details(whenable, with_zone: false)
    whenable.send(:concise_when_details, current_account ? current_account.time_zone : session[:time_zone], with_zone: with_zone)
  end

  def when_details(whenable, with_zone: true)
    whenable.send(:when_details, current_account ? current_account.time_zone : session[:time_zone], with_zone: with_zone)
  end

  def when_details_parts(whenable, with_zone: true)
    whenable.send(:when_details_parts, current_account ? current_account.time_zone : session[:time_zone], with_zone: with_zone)
  end

  # An event's dates and times as a span, for a card that cp caches for every viewer, so they can't be in the viewer's
  # zone. They're in the event's zone; where they'd be shown in the viewer's (online events and those with no zone),
  # with its label, and the span carries the times for app.js (localTimes) to show them in the viewer's instead: their
  # account's, or failing that the browser's.
  # format: :when (when_details), :when_zone (with the zone), :start_date (a card's badge) or :start_month (a recording's)
  def local_time_tag(event, format, **options)
    zone = event.time_zone_or_default
    start_date = event.start_time.in_time_zone(zone).to_date
    local = event.shown_in_viewers_zone?
    text = case format
           when :when then event.when_details(zone, with_zone: local)
           when :when_zone then event.when_details(zone)
           when :start_date then (start_date == event.end_time.in_time_zone(zone).to_date ? start_date.to_fs(:no_year) : t('helpers.date_helpers.starts', date: start_date.to_fs(:no_year)))
           when :start_month then start_date.to_fs(:month_year)
           end
    if local
      options = options.merge('data-local-time' => format, 'data-start' => event.start_time.utc.iso8601, 'data-end' => event.end_time.utc.iso8601)
    end
    content_tag(:span, text, options)
  end

  # A date from params, or nil if it isn't one: ?from[x]=... gives a hash, which Date.parse raises a TypeError on,
  # and Date.parse raises a plain ArgumentError (not a Date::Error) on a string over 128 bytes (not characters:
  # 65 é's are 130 bytes)
  def parse_date(date)
    return unless date.is_a?(String) && date.bytesize <= 128

    Date.parse(date)
  rescue Date::Error
    nil
  end
end
