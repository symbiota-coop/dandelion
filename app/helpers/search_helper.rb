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
  rescue StandardError, Dragonfly::Shell::CommandFailed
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

  def perform_full_search(q, model_class)
    config = search_type_config[model_class]
    return unless config

    scope = model_class.search_scope
    prefix = search_prefix(model_class)
    var_name = "@#{model_to_search_type(model_class)}"

    # Handle exact match redirects (check original params[:q] for prefix)
    if params[:q]&.starts_with?("#{prefix}:")
      exact_scope = scope.and(search_name_field(model_class) => q)
      redirect config[:redirect_path].call(exact_scope.first) if exact_scope.count == 1
    end

    pipeline_metadata = {}
    results = model_class.search(q, scope, limit: 100, build_records: true, phrase_boost: 1.5, fuzzy_text: true, vector_weight: 0.5,
                                 pipeline_metadata: pipeline_metadata)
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
