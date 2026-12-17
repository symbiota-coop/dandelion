# Splits what someone typed in the search box among the fields of a listing's search form, as they'd have filled it in
# themselves: 'yoga in devon' is yoga, near devon. /search's precise search options link (POST /search/precise) uses
# it. An AI does the splitting, so it copes with any wording and language. Each answer is kept for a day, by listing,
# words and the searcher's today, since 'this weekend' depends on the day
class SearchQuerySplitter
  # Each listing that has fields besides its words, and those fields: organisations and gatherings have only words
  FIELDS = {
    'events' => %w[near from to online in_person],
    'private_sessions' => %w[near online in_person]
  }.freeze
  # What each listing holds, for the prompt
  LISTINGS = {
    'events' => 'events',
    'private_sessions' => "private sessions (one-to-one sessions with a practitioner, like a massage or coaching)"
  }.freeze
  # The word for what each listing holds, for the prompt's example of a word to leave out
  LISTING_WORDS = { 'events' => 'events', 'private_sessions' => 'sessions' }.freeze
  # Each split costs an OpenRouter request (about $0.0001 to $0.0002, Dec 2026), and anyone can ask for one, signed in or
  # not, so there's one cap on them all, an hour at a time: at most about $13 a month, whoever's asking. Past it,
  # searches take all the words as they are until the hour's up, and the admins are emailed the first time it's reached
  HOURLY_LIMIT = 100
  # It's a click waiting on the answer: past this, the search takes all the words as they are
  TIMEOUT_SECONDS = 5
  CACHE_PERIOD = 1.day

  class << self
    # The answer kept for these words, or nil if there's none
    def cached(query, type:, today:)
      cache.read(cache_key(query, type, today))
    end

    # The form's fields for these words, as params ('q' and those FIELDS has for the listing that apply), or nil if the
    # AI can't be reached or makes no sense of them
    def split(query, type:, today:)
      fields = FIELDS.fetch(type)
      return unless within_limit?

      answer = OpenRouter.chat(prompt(query, type, today), schema: schema(fields), timeout: TIMEOUT_SECONDS)
      params = tidy(answer, fields)
      cache.write(cache_key(query, type, today), params, expires_in: CACHE_PERIOD) if params
      params
    rescue Faraday::Error
      nil
    rescue StandardError => e
      # An answer that isn't JSON, or none (OpenRouter's error, which chat parses as nil): the search still works
      ErrorReporting.capture_exception(e)
      nil
    end

    def cache
      @cache ||= ActiveSupport::Cache::RedisCacheStore.new(url: ENV['REDIS_URL'], namespace: 'search-query-splitter')
    end

    private

    # Counts one more split, in Rack::Attack's cache (Redis), and says whether that's still within the hour's cap; the
    # first one past it emails the admins. If Redis is down, nothing is counted, so nothing is capped
    def within_limit?
      count = Rack::Attack.cache.count('search-query-splitter:splits', 1.hour)
      alert_limit_reached if count == HOURLY_LIMIT + 1
      count <= HOURLY_LIMIT
    end

    def alert_limit_reached
      Mailer.deliver(
        to: Account.and(admin: true),
        subject: '[Dandelion] Search splitting reached its hourly limit',
        text: "#{HOURLY_LIMIT} searches were split by AI (SearchQuerySplitter) within the hour, so searches take all their words as they are " \
              "until the hour's up.\n\nIf it's real use, raise SearchQuerySplitter::HOURLY_LIMIT (lib/ai/search_query_splitter.rb). " \
              'If not, someone is searching to use it up, which costs at most the cap.'
      )
    rescue StandardError => e
      ErrorReporting.capture_exception(e)
    end

    def cache_key(query, type, today)
      "#{type}:#{today.iso8601}:#{query.strip.downcase}"
    end

    def prompt(query, type, today)
      fields = FIELDS.fetch(type)
      lines = [
        "Someone searched Dandelion, a site listing #{LISTINGS.fetch(type)}, for the words at the end. Split them among the fields of its search form, as they would have filled it in themselves:",
        "- q: what they're looking for, in their own words (like yoga, breathwork or ecstatic dance), without the words that went into another field, only joined them to it or only name what the site lists (like in, near, online, this weekend, events or sessions). Empty if nothing's left",
        '- near: the place they named (a town, region or country), in their language, with the capitals its name has (Devon, Isle of Wight), or null'
      ]
      if fields.include?('from')
        lines << "- from and to: the first and last dates they asked for, as YYYY-MM-DD, or null. Today is #{Date::DAYNAMES[today.wday]} #{today.iso8601}, and a date with no year is the next one to come"
      end
      lines += [
        '- online: true only if they asked for something online',
        "- in_person: true only if they said in person (naming a place doesn't count)",
        'Leave a field empty rather than guess. The words may be in any language: keep q and near in it.',
        "For example: yoga in devon is q yoga, near Devon. online #{LISTING_WORDS.fetch(type)} is q empty, online. Sunday Sessions Leeds is q Sunday Sessions, near Leeds, as a name keeps all its words.",
        '',
        "Search: #{query}"
      ]
      lines.join("\n")
    end

    # Strict structured output: every field is in the answer, null or false when it's empty
    def schema(fields)
      properties = { q: { type: 'string' } }
      properties[:near] = { type: %w[string null] } if fields.include?('near')
      if fields.include?('from')
        properties[:from] = { type: %w[string null] }
        properties[:to] = { type: %w[string null] }
      end
      properties[:online] = { type: 'boolean' }
      properties[:in_person] = { type: 'boolean' }
      { type: 'object', properties: properties, required: properties.keys.map(&:to_s), additionalProperties: false }
    end

    # The answer as the form's params, taking only what makes sense: dates that are dates, in order, and online or in
    # person but not both
    def tidy(answer, fields)
      return unless answer.is_a?(Hash) && answer['q'].is_a?(String)

      params = { 'q' => answer['q'].strip }
      params['near'] = answer['near'].strip if fields.include?('near') && answer['near'].is_a?(String) && answer['near'].strip.present?
      if fields.include?('from')
        from = date(answer['from'])
        to = date(answer['to'])
        to = nil if from && to && to < from
        params['from'] = from.iso8601 if from
        params['to'] = to.iso8601 if to
      end
      online = answer['online'] == true
      in_person = answer['in_person'] == true
      params['online'] = '1' if online && !in_person
      params['in_person'] = '1' if in_person && !online
      params
    end

    def date(value)
      Date.iso8601(value) if value.is_a?(String)
    rescue Date::Error
      nil
    end
  end
end
