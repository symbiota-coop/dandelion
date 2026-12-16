# Moon phase and Wheel of the Year (no external gems), for the header's moon and the Wheel of the Year page
# (app/views/wheel_of_the_year.erb, which shows wheel_of_the_year).
# Moon: based on known new moon reference and synodic month length.
# Wheel: 8 sabbats (4 solar + 4 cross-quarter); solar dates use astronomical approximations.
ALMANAC_LUNAR_MONTH = 29.530588853
ALMANAC_KNOWN_NEW_MOON = Time.utc(2000, 1, 6, 6, 14, 0)

ALMANAC_MOON_PHASES = {
  0..1 => { key: 'new_moon', icon: '🌑' },
  1..6.38 => { key: 'waxing_crescent', icon: '🌒' },
  6.38..8.38 => { key: 'first_quarter', icon: '🌓' },
  8.38..13.76 => { key: 'waxing_gibbous', icon: '🌔' },
  13.76..15.76 => { key: 'full_moon', icon: '🌕' },
  15.76..21.14 => { key: 'waning_gibbous', icon: '🌖' },
  21.14..23.14 => { key: 'last_quarter', icon: '🌗' },
  23.14..ALMANAC_LUNAR_MONTH => { key: 'waning_crescent', icon: '🌘' }
}.freeze

ALMANAC_SOLAR_EVENTS = {
  march_equinox: [2_451_623.80984, 365_242.37404, 0.05169, -0.00411, -0.00057],
  june_solstice: [2_451_716.56767, 365_241.62603, 0.00325, 0.00888, -0.00030],
  september_equinox: [2_451_810.21715, 365_242.01767, -0.11575, 0.00337, 0.00078],
  december_solstice: [2_451_900.05952, 365_242.74049, -0.06223, -0.00823, 0.00032]
}.freeze

# The festivals in order round the wheel from Yule: the solar ones with their solstice or equinox in each hemisphere,
# and the cross-quarter days with their traditional dates, as the [month, day] they start and the one they end, if later
ALMANAC_FESTIVALS = [
  { id: 'yule', name: 'Yule', north: :december_solstice, south: :june_solstice },
  { id: 'imbolc', name: 'Imbolc', traditional: { north: [[2, 1], [2, 2]], south: [[8, 1], [8, 2]] } },
  { id: 'ostara', name: 'Ostara', north: :march_equinox, south: :september_equinox },
  { id: 'beltane', name: 'Beltane', traditional: { north: [[5, 1]], south: [[10, 31], [11, 1]] } },
  { id: 'litha', name: 'Litha', north: :june_solstice, south: :december_solstice },
  { id: 'lughnasadh', name: 'Lughnasadh', traditional: { north: [[8, 1]], south: [[2, 1]] } },
  { id: 'mabon', name: 'Mabon', north: :september_equinox, south: :march_equinox },
  { id: 'samhain', name: 'Samhain', traditional: { north: [[10, 31]], south: [[4, 30], [5, 1]] } }
].freeze

Dandelion::App.helpers do
  def moon_age(time = Time.now)
    ((time.utc - ALMANAC_KNOWN_NEW_MOON) / 86_400) % ALMANAC_LUNAR_MONTH
  end

  def moon_phase(time = Time.now)
    lunar_age = moon_age(time)
    ALMANAC_MOON_PHASES.find { |range, _| range.cover?(lunar_age) }&.last
  end

  # The moon phase's name, from helpers.almanac_helper.moon.<key> (one for each key in ALMANAC_MOON_PHASES)
  def moon_name(time = Time.now)
    key = moon_phase(time)&.dig(:key)
    t("helpers.almanac_helper.moon.#{key}") if key
  end

  def moon_icon(time = Time.now)
    moon_phase(time)&.dig(:icon)
  end

  def solar_jde(event, year)
    c0, c1, c2, c3, c4 = ALMANAC_SOLAR_EVENTS.fetch(event)
    t = (year - 2000) / 1000.0
    c0 + (c1 * t) + (c2 * (t**2)) + (c3 * (t**3)) + (c4 * (t**4))
  end

  # A traditional date's first day in a year: 31 October – 1 November is 31 October
  def traditional_date(days, year)
    Date.new(year, *days.first)
  end

  # A traditional date in the page's language: 1st May, 1st–2nd February, 31st October – 1st November (any year will do:
  # none of them is 29 February)
  def traditional_dates_text(days)
    from, to = days.map { |month, day| Date.new(2001, month, day) }
    return LocaleDates.date(from, :day_month) unless to
    return "#{LocaleDates.date(from, :day_alone)}–#{LocaleDates.date(to, :day_month)}" if from.month == to.month

    "#{LocaleDates.date(from, :day_month)} – #{LocaleDates.date(to, :day_month)}"
  end

  # A Julian Day counts from noon UTC, and the Unix epoch is JD 2440587.5
  def solar_time(event, year)
    Time.at((solar_jde(event, year) - 2_440_587.5) * 86_400).utc
  end

  # Every festival in the given years, in order, with the date it's kept. A solar festival is kept on its solstice or
  # equinox (at), a cross-quarter day on its traditional date, with its astronomical midpoint between the solstices and
  # equinoxes either side of it (at)
  def festival_timeline(years, hemisphere: :north)
    solar = years.flat_map do |year|
      ALMANAC_FESTIVALS.each_with_index.filter_map { |festival, i| [i, solar_time(festival[hemisphere], year)] if festival[hemisphere] }
    end.sort_by(&:last)

    solar.each_with_index.flat_map do |(i, at), n|
      entries = [{ festival: ALMANAC_FESTIVALS[i], at: at, date: at.to_date }]
      if (following = solar[n + 1])
        cross = ALMANAC_FESTIVALS[(i + 1) % ALMANAC_FESTIVALS.size]
        midpoint = Time.at((at.to_r + following.last.to_r) / 2).utc
        entries << { festival: cross, at: midpoint, date: traditional_date(cross[:traditional][hemisphere], midpoint.year) }
      end
      entries
    end
  end

  def next_sabbat(date = Time.zone.today)
    today = date.is_a?(Date) ? date : date.to_date
    entry = festival_timeline((today.year - 1)..(today.year + 1)).find { |e| e[:date] >= today }
    [entry[:date], entry[:festival]]
  end

  # What the Wheel of the Year page shows: the festivals, in order, with their names and traditional dates in the
  # page's language; each one
  # from two years back to two years on in each hemisphere, with its solstice, equinox or midpoint (at), which the page
  # turns into dates in the viewer's timezone, and a cross-quarter day's traditional date (date)
  def wheel_of_the_year(time = Time.now)
    years = (time.year - 2)..(time.year + 2)
    {
      festivals: ALMANAC_FESTIVALS.map do |festival|
        festival.slice(:id, :name).merge(traditional: festival[:traditional]&.transform_values { |days| traditional_dates_text(days) }).compact
      end,
      timeline: %i[north south].to_h do |hemisphere|
        [hemisphere, festival_timeline(years, hemisphere: hemisphere).map do |e|
          { id: e[:festival][:id], at: e[:at].iso8601, date: (e[:date].iso8601 if e[:festival][:traditional]) }.compact
        end]
      end
    }
  end
end
