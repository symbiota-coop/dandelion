Dandelion::App.helpers do
  def search_type_config
    {
      Event => {
        icon: 'bi-calendar-event',
        redirect_path: ->(item) { "/e/#{item.slug}" },
        label_formatter: ->(item) { "#{item.name} (#{concise_when_details(item)})" },
        subtitle: ->(item) { concise_when_details(item) },
        image: ->(item) { item.image&.thumb('992x992') }
      },
      Account => {
        icon: 'bi-person-fill',
        redirect_path: ->(item) { params[:message] ? "/messages/#{item.username}" : "/u/#{item.username}" },
        label_formatter: ->(item) { item.name },
        subtitle: ->(item) { "@#{item.username}" }
      },
      Organisation => {
        icon: 'bi-flag-fill',
        redirect_path: ->(item) { "/o/#{item.slug}" },
        label_formatter: ->(item) { item.name },
        subtitle: ->(item) { I18n.t('helpers.search_helper.followers', count: item.followers_count.to_i) },
        image: ->(item) { item.image&.thumb('200x200') }
      },
      Gathering => {
        icon: 'bi-moon-fill',
        redirect_path: ->(item) { "/g/#{item.slug}" },
        label_formatter: ->(item) { item.name },
        subtitle: ->(item) { I18n.t('helpers.search_helper.members', count: item.membership_count.to_i) },
        image: ->(item) { item.image&.thumb('400x400') }
      },
      # Named by title rather than name
      PrivateSession => {
        icon: 'bi-person-hearts',
        name_field: :title,
        redirect_path: ->(item) { "/ps/#{item.slug}" },
        label_formatter: ->(item) { item.title },
        subtitle: ->(item) { item.account&.name },
        image: ->(item) { item.image&.thumb('400x400#') }
      }
    }
  end

  # An account's avatar (or Gravatar), or the record's image. Nil when it has none, or it can't be read
  def search_result_image_url(model_class, config, item)
    url = model_class == Account ? item.image_thumb_or_gravatar_url : config[:image]&.call(item)&.url
    u(url)
  rescue Dragonfly::Shell::CommandFailed
    nil
  rescue StandardError => e
    ErrorReporting.capture_exception(e)
    nil
  end

  # The field a type's records are named by, which its prefixed searches (gathering:"Name") give
  def search_name_field(model_class)
    search_type_config.dig(model_class, :name_field) || :name
  end

  # The listing with search fields for these params (q and its fields) on the /search tab of type, or nil for a tab
  # with no listing (people)
  def precise_search_url(type, params)
    path = { 'events' => '/events', 'organisations' => '/organisations', 'gatherings' => '/gatherings', 'private_sessions' => '/private_sessions' }[type]
    return unless path

    # search=1 opens the events listing's search fields and hides its popular locations
    params = { 'search' => 1 }.merge(params) if type == 'events'
    "#{path}?#{params.reject { |_, value| value.blank? }.map { |key, value| "#{key}=#{ERB::Util.url_encode(value.to_s)}" }.join('&')}"
  end

  def search_type_to_model(type_string)
    type_string&.classify&.constantize
  rescue NameError
    nil
  end

  def model_to_search_type(model_class)
    model_class.name.underscore.pluralize
  end

  def search_prefix(model_class)
    model_class.name.underscore
  end

  def perform_ajax_search(q, model_class = nil)
    results = []

    search_type_config.each do |config_model_class, config|
      next if model_class && config_model_class != model_class

      scope = config_model_class.search_scope
      # Most words must match (most_words), so a list of 5 per type isn't filled with records sharing one word
      items = config_model_class.search(q, scope, limit: 5, build_records: true, phrase_boost: 1.5, fuzzy_text: true, vector_weight: 0, most_words: true)
      prefix = search_prefix(config_model_class)
      results += items.map do |item|
        name = item.send(search_name_field(config_model_class))
        {
          label: config[:label_formatter].call(item),
          value: %(#{prefix}:"#{name}"),
          icon: config[:icon],
          # For the search modal (header_search.js): the record's own page, its picture and a line under its name
          name: name,
          url: config[:redirect_path].call(item),
          image: search_result_image_url(config_model_class, config, item),
          subtitle: config[:subtitle]&.call(item)
        }
      end
    end

    results
  end

  # The fields of the type's listing for these words: split among them where it has any (SearchQuerySplitter)
  def split_search(q, type)
    return { 'q' => q.to_s } unless SearchQuerySplitter::FIELDS.key?(type) && q.is_a?(String) && q.length <= 200

    SearchQuerySplitter.split(q, type: type, today: Time.zone.today)
  end

  # /search's events and private sessions, when the words name a place, dates or online or in person: those narrow the
  # records and the rest of the words are searched for among them ('yoga in devon' is yoga among the events in Devon).
  # One word is a topic or a name, so isn't split. Sets @split to what was applied, which the page shows
  def split_full_search(q, model_class)
    type = model_to_search_type(model_class)
    return if !SearchQuerySplitter::FIELDS.key?(type) || !q.is_a?(String) || q.split.length < 2 || q.length > 200

    fields = split_search(q, type)
    @split = { 'q' => fields['q'] }
    scope = model_class == Event ? split_events_scope(fields) : model_class.search_scope
    # The place and online or in person aren't in the Atlas indexes, so go in an $and, which Searchable matches after the
    # search: there are few enough events and private sessions that its top results hold those near anywhere
    conditions = []
    if fields['near'] && (bounding_box = Location.bounds_for(fields['near']))
      conditions << { coordinates: { '$geoWithin' => { '$box' => bounding_box } } }
      @split['near'] = fields['near']
    end
    if (delivery = %w[online in_person].find { |field| fields[field] })
      conditions << split_delivery_condition(model_class, delivery)
      @split[delivery] = true
    end
    return @split = nil if @split.keys == ['q']

    conditions.any? ? scope.and('$and' => conditions) : scope
  end

  # The events on the dates the words name, or all those /search covers. The dates go into the search's own start_time
  # range, which Atlas filters both its text and vector searches on
  def split_events_scope(fields)
    from = parse_date(fields['from'])
    to = parse_date(fields['to'])
    start_time = { '$gte' => [from&.in_time_zone, 1.week.ago].compact.max }
    start_time['$lt'] = (to + 1).in_time_zone if to
    @split['from'] = from if from
    @split['to'] = to if to
    Event.live.publicly_visible.browsable.and(start_time: start_time)
  end

  # Online or in person, as each listing's own filter has it: a private session offered both ways is under each
  def split_delivery_condition(model_class, delivery)
    return { delivery: { '$in' => [delivery, 'either'] } } if model_class == PrivateSession

    { location: delivery == 'online' ? 'Online' : { '$ne' => 'Online' } }
  end

  # What split_full_search applied besides the words, for the line above the results: near devon, from Sat 9th Jan
  # to Mon 11th Jan, online
  def split_filters_text(split)
    from = split['from']&.to_s(:short_no_year)
    to = split['to']&.to_s(:short_no_year)
    filters = []
    filters << t('helpers.search_helper.split_near', place: split['near']) if split['near']
    filters << if from && to
                 from == to ? t('helpers.search_helper.split_on', date: from) : t('helpers.search_helper.split_from_to', from: from, to: to)
               elsif from
                 t('helpers.search_helper.split_from', date: from)
               elsif to
                 t('helpers.search_helper.split_to', date: to)
               end
    filters << t('helpers.search_helper.split_online') if split['online']
    filters << t('helpers.search_helper.split_in_person') if split['in_person']
    filters.compact.join(', ')
  end

  # The listing's params for what split_full_search applied, for the precise search options link
  def split_listing_params(split)
    split.transform_values { |value| value == true ? '1' : (value.respond_to?(:iso8601) ? value.iso8601 : value) }
  end

  def perform_full_search(q, model_class)
    config = search_type_config[model_class]
    return unless config

    scope = model_class.search_scope
    # Handle exact match redirects (check original params[:q] for prefix), before the split takes words out of the name:
    # private_session:"Online Coaching" is the one with that title, not an online one titled Coaching
    if params[:q]&.starts_with?("#{search_prefix(model_class)}:")
      exact_scope = scope.and(search_name_field(model_class) => q)
      redirect config[:redirect_path].call(exact_scope.first) if exact_scope.count == 1
    end

    if (split_scope = split_full_search(q, model_class))
      scope = split_scope
      q = @split['q']
    end
    var_name = "@#{model_to_search_type(model_class)}"

    pipeline_metadata = {}
    results = if @split && q.length < 3
                # Nothing left to search for but the place or dates ('events in devon'): those events, soonest first, or
                # those private sessions, most vouched for first, as their listing has them
                scope.order(model_class == Event ? 'start_time asc' : 'vouches_count desc, created_at desc').limit(100).to_a
              else
                # Narrowed by a place or online or in person, which Atlas matches after taking its top results (twice the
                # limit from each of its text and vector searches), so more of them: 'yoga' is in 247 of the ~1000 events
                # searched (Dec 2026), and its top 200 missed some in Devon
                limit = @split ? 250 : 100
                model_class.search(q, scope, limit: limit, build_records: true, phrase_boost: 1.5, fuzzy_text: true, vector_weight: 0.5,
                                             pipeline_metadata: pipeline_metadata)
              end
    @search_pipeline = pipeline_metadata[:pipeline]

    results = results.uniq { |e| [e.name, e.location] } if model_class == Event

    page = results.paginate(page: params[:page], per_page: 20)
    # Reload the page's events with their key associations, so event cards missing from the fragment cache
    # don't each query their organisation, tags, facilitators and cohosts
    page.replace(Event.with_key_includes.without(:voyage_embedding).in_id_order(page.map(&:id))) if model_class == Event
    # and private sessions with their accounts, which each card shows
    if model_class == PrivateSession
      by_id = PrivateSession.includes(:account).and(:id.in => page.map(&:id)).index_by(&:id)
      page.replace(page.map { |private_session| by_id[private_session.id] })
    end

    instance_variable_set(var_name, page)
  end

  def parse_search_query(q)
    return [nil, q] unless q

    search_type_config.each_key do |model_class|
      prefix = search_prefix(model_class)
      next unless q.starts_with?("#{prefix}:")

      # If it doesn't have quotes, add them around the value
      q = q.sub(/#{prefix}:\s*(.+)/, "#{prefix}:\"\\1\"") unless q.match?(/#{prefix}\s*:"/)
      match = q.match(/#{prefix}\s*:"(.+)"/)
      return [model_to_search_type(model_class), match[1].strip] if match
    end

    [nil, q]
  end
end
