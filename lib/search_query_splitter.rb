# Splits what someone typed in the search box among the fields of a listing's search form, as they'd have filled it in
# themselves: 'yoga in devon tomorrow' is yoga, near Devon, from and to tomorrow. /search's events and private sessions use
# it, and its precise search options link. It goes by rules, as searches are simple (a topic, then perhaps a place, then perhaps a day) and an
# AI's answer took one to three seconds: it knows the places in config/search_places.yml, and days and dates in each
# language people read the site in. What it doesn't recognise stays in the words searched for
class SearchQuerySplitter
  # Each listing that has fields besides its words, and those fields: organisations and gatherings have only words
  FIELDS = {
    'events' => %w[near from to online in_person],
    'private_sessions' => %w[near online in_person]
  }.freeze

  # The edges of a word, in the text as normalise leaves it
  START = '(?<![[:alnum:]])'.freeze
  FINISH = '(?![[:alnum:]])'.freeze

  PLACES, AMBIGUOUS_PLACES, PLACE_ALIASES = YAML.load_file(File.expand_path('../config/search_places.yml', __dir__)).values_at('places', 'ambiguous', 'aliases')
                                                .then { |places, ambiguous, aliases| [places.flatten.freeze, ambiguous.flatten.freeze, aliases.freeze] }

  # The first and last day each of these phrases means (lib.search_query_splitter, in app/locale/lib.yml)
  RELATIVE_DAYS = {
    today: ->(today) { [today, today] },
    tomorrow: ->(today) { [today + 1, today + 1] },
    this_weekend: ->(today) { [[today, today.end_of_week - 1].max, today.end_of_week] },
    next_weekend: ->(today) { [today.end_of_week + 6, today.end_of_week + 7] },
    this_week: ->(today) { [today, today.end_of_week] },
    next_week: ->(today) { [today.end_of_week + 1, today.end_of_week + 7] },
    this_month: ->(today) { [today, today.end_of_month] },
    next_month: ->(today) { [today.next_month.beginning_of_month, today.next_month.end_of_month] }
  }.freeze
  # Months that are also words or names (may, march, April), as normalise leaves them, so need a day or an in
  AMBIGUOUS_MONTHS = %w[march april avril abril august].freeze

  class << self
    # The form's fields for these words, as params: 'q', and those of FIELDS for the listing that the words name
    def split(query, type:, today:)
      new(query, type, today).split
    end

    # In small letters without accents, each letter in its own place, so that where something is found in it is where it
    # is in the text
    def normalise(text)
      text.chars.map { |char| "’‘".include?(char) ? "'" : char.unicode_normalize(:nfd)[0].downcase[0] }.join
    end

    # Each known place by its normalised name, with spaces for hyphens
    def places
      @places ||= index(PLACES).merge(PLACE_ALIASES)
    end

    def ambiguous_places
      @ambiguous_places ||= index(AMBIGUOUS_PLACES)
    end

    # The number of each month by its normalised name, in every language, and by its English abbreviation
    def months
      @months ||= names(:month_names, Date::MONTHNAMES).merge(Date::ABBR_MONTHNAMES.each_with_index.to_h.compact_blank.except(nil).transform_keys(&:downcase), 'sept' => 9)
    end

    # The number of each day of the week (Sunday is 0) by its normalised name, with spaces for hyphens, in every
    # language
    def weekdays
      @weekdays ||= names(:day_names, Date::DAYNAMES)
    end

    # A pattern for any of these, longest first, with a space or a hyphen between words
    def one_of(names)
      "(?:#{names.map { |name| normalise(name) }.uniq.sort_by { |name| -name.length }.map { |name| name.split(/[ -]/).map { |word| Regexp.escape(word) }.join('[ -]') }.join('|')})"
    end

    # A pattern for the ways to say a phrase of lib.search_query_splitter, in any language, with patterns for its values
    def phrase(key, **values)
      ways = Translation::LOCALES.keys.flat_map { |locale| I18n.t("lib.search_query_splitter.#{key}", locale: locale) }
      values.reduce(one_of(ways)) { |pattern, (name, value)| pattern.gsub(Regexp.escape("%{#{name}}"), value) }
    end

    def patterns
      @patterns ||= place_patterns.merge(date_patterns).merge(
        online: /#{START}#{phrase(:online)}#{FINISH}/,
        in_person: /#{START}#{phrase(:in_person)}#{FINISH}/,
        listing: FIELDS.keys.to_h { |type| [type, at_an_end(phrase(type))] }
      )
    end

    private

    def at_an_end(pattern)
      /\A#{pattern}#{FINISH}|#{START}#{pattern}\z/
    end

    def place_patterns
      clear, any = [places.keys, places.keys + ambiguous_places.keys].map { |names| "(?:the )?(?:#{phrase(:directions)} )?#{one_of(names)}" }
      {
        near: /#{START}#{phrase(:near)} (?<place>#{any}(?:,? #{clear})?)#{FINISH}/,
        only: /\A(?<place>#{any}(?:,? #{clear})?)\z/,
        last: /#{START}(?<place>#{clear}(?:,? #{clear})?)\z/,
        first: /\A(?<place>#{clear}(?:,? #{clear})?)#{FINISH}/,
        joining: /(?:#{START}#{phrase(:joining)}|[&+]) ?\z/
      }
    end

    def date_patterns
      month = "(?<month>#{one_of(months.keys)})\\.?"
      ordinal = '(?:st|nd|rd|th|\\.)?'
      year = '(?:,? (?<year>20\d\d))?'
      days = "(?<day>\\d\\d?)#{ordinal}(?: ?(?:[-–]|#{phrase(:to_date)}) ?(?<last>\\d\\d?)#{ordinal})?"
      on = "(?:#{phrase(:on_date)} )?"
      weekday = "(?<weekday>#{one_of(weekdays.keys)})"
      part = " ?#{phrase(:part_of_day)}"
      relative = RELATIVE_DAYS.keys.to_h { |name| [name, at_an_end("#{phrase(name)}(?:#{part})?")] }
      relative.merge(
        day_month: /#{START}#{on}#{days} ?(?:#{phrase(:of_month)} )?#{month}#{year}#{FINISH}/,
        month_day: /#{START}#{on}#{month} #{days}#{year}#{FINISH}/,
        in_month: /#{START}#{phrase(:in_month)} #{month}#{year}#{FINISH}/,
        last_month: /#{START}(?<month>#{one_of(months.keys.select { |name| name.length > 4 } - AMBIGUOUS_MONTHS)})#{year}\z/,
        next_weekday: /#{START}#{phrase(:next_weekday, weekday: weekday)}(?:#{part})?#{FINISH}/,
        weekday: /#{START}(?:#{phrase(:on_weekday, weekday: weekday)}(?:#{part})?#{FINISH}|#{weekday}#{part}#{FINISH}|#{weekday}\z)/
      )
    end

    def index(names)
      names.to_h { |name| [normalise(name).tr('-', ' '), name] }
    end

    def names(key, english)
      ([english] + (Translation::LOCALES.keys - ['en']).map { |locale| I18n.t("date.#{key}", locale: locale) })
        .flat_map { |list| list.each_with_index.reject { |name, _| name.blank? } }.to_h { |name, number| [normalise(name).tr('-', ' '), number] }
    end
  end

  def initialize(query, type, today)
    @words = query.squish
    @type = type
    @dated = FIELDS.fetch(type).include?('from')
    @today = today
  end

  def split
    params = {}
    if take(:online)
      params['online'] = '1'
    elsif take(:in_person)
      params['in_person'] = '1'
    end
    dates = take_dates if @dated
    if (place = take_place)
      params['near'] = place
      # yoga this weekend in totnes: the dates are last once the place is out
      dates ||= take_dates if @dated
    end
    params['from'], params['to'] = dates.map(&:iso8601) if dates
    2.times { take(self.class.patterns[:listing][@type]) } if params.any?
    { 'q' => @words }.merge(params)
  end

  private

  # Takes what the pattern (or one of patterns, by its name) matches out of the words, returning the match, unless the
  # block says it isn't what it looks like
  def take(pattern)
    pattern = self.class.patterns.fetch(pattern) if pattern.is_a?(Symbol)
    match = pattern.match(self.class.normalise(@words))
    return unless match
    return if block_given? && !yield(match)

    @words = "#{@words[0...match.begin(0)]} #{@words[match.end(0)..]}".squish.gsub(/\A[,;–-]+ | ?[,;–-]+\z/, '')
    match
  end

  def take_place
    match = take(:only) || take(:near)
    match ||= take(:last) { |found| !found.pre_match.match?(self.class.patterns[:joining]) }
    match ||= take(:first)
    match && place_name(match[:place])
  end

  # A place with the capitals and accents its name has, whichever were typed: east london is East London, sf San Francisco
  def place_name(found)
    found = found.delete_prefix('the ').tr('-', ' ').squish
    known = self.class.places.merge(self.class.ambiguous_places)
    found.gsub(/#{START}#{self.class.one_of(known.keys)}#{FINISH}|#{START}#{self.class.phrase(:directions)}#{FINISH}/) { |name| known[name] || name.capitalize }
  end

  # The first and last day the words name, if they name any
  def take_dates
    RELATIVE_DAYS.each { |name, days| return days.call(@today) if take(name) }
    take_dates_of_month || take_month || take_weekday
  end

  # 9 jan, 9th to 10th of January, january 9 2027
  def take_dates_of_month
    dates = nil
    %i[day_month month_day].each do |name|
      take(name) do |match|
        month = self.class.months[match[:month]]
        from, to = [match[:day], match[:last] || match[:day]].map { |day| date(match[:year], month, day.to_i) }
        dates = [from, to] if from && to && from <= to
      end
      return dates if dates
    end
    nil
  end

  # In january, or january last: what's left of it if it's this month
  def take_month
    match = take(:in_month) || take(:last_month)
    return unless match

    month = self.class.months[match[:month]]
    year = match[:year]&.to_i || (month < @today.month ? @today.year + 1 : @today.year)
    first = Date.new(year, month, 1)
    [first.month == @today.month && first.year == @today.year ? @today : first, first.end_of_month]
  end

  # Friday is the next one, today if it's Friday, and next friday the next after today
  def take_weekday
    if (match = take(:next_weekday))
      from = @today + 1
    elsif (match = take(:weekday))
      from = @today
    else
      return
    end
    day = from + ((self.class.weekdays[match[:weekday].tr('-', ' ')] - from.wday) % 7)
    [day, day]
  end

  # A date with no year is the next one to come
  def date(year, month, day)
    return (Date.new(year.to_i, month, day) if Date.valid_date?(year.to_i, month, day)) if year

    [@today.year, @today.year + 1].filter_map { |y| Date.new(y, month, day) if Date.valid_date?(y, month, day) }.find { |found| found >= @today }
  end
end
