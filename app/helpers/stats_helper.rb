Dandelion::App.helpers do
  # How many rows /stats/donations and /stats/organisations list, the events or organisations that raised or sold the
  # most: 100, or ?top=
  def stats_listed
    params[:top] ? params[:top].to_i.clamp(1, 1000) : 100
  end

  # The checks behind /stats/caches: each compares caches mirrored from other collections with what those collections
  # say, and with fix rebuilds the ones out of sync. The hosts check reads cohosts_ids_cache, so it runs after the
  # cohosts check. field is the event field an event check compares; an account check's entries name their own fields
  def cache_checks(fix: false)
    [
      { name: t('helpers.stats_helper.account_organisation_caches'),
        description: t('helpers.stats_helper.account_organisation_caches_description'),
        run: -> { Account.check_organisation_cache_sync(fix: fix) } },
      { name: t('helpers.stats_helper.event_co_hosts'), field: 'cohosts_ids_cache',
        description: t('helpers.stats_helper.event_co_hosts_description'),
        run: -> { Event.check_cohosts_cache_sync(fix: fix) } },
      { name: t('helpers.stats_helper.event_hosts'), field: 'hosts_ids_cache',
        description: t('helpers.stats_helper.event_hosts_description'),
        run: -> { Event.check_hosts_cache_sync(fix: fix) } }
    ].map do |check|
      out_of_sync, ms = ServerChecks.timed { check[:run].() }
      check.except(:run).merge(out_of_sync:, ms:)
    end
  end

  # The database's collections for /stats/collections, largest on disk first, each saying whether a Mongoid model
  # (ours or a gem's, like delayed_job's) uses it
  def collection_stats
    db = Mongoid.default_client.database
    # Mongoid.models rather than every class in ObjectSpace, some of which (RubyGems' Gem::Molinillo::DependencyGraph::Log)
    # break on include?
    model_collections = Mongoid.models.reject(&:embedded?).to_set { |model| model.collection.name }

    db.collection_names.reject { |name| name.start_with?('system.') }.map do |name|
      stats = db.command(collStats: name).first
      { name: name, count: stats['count'] || 0, size: stats['size'] || 0, storage_size: stats['storageSize'] || 0,
        index_size: stats['totalIndexSize'] || 0, avg_obj_size: stats['avgObjSize'] || 0, model: model_collections.include?(name) }
    end.sort_by { |c| -c[:storage_size] }
  end

  # Indexes code names in a hint, which fails if the index is gone, by collection and name or key
  def hinted_indexes
    [{ collection: Event.collection.name, name: Event::HOSTS_INDEX },
     { collection: Trace.collection.name, key: Trace::SUMMARY_INDEX.stringify_keys },
     { collection: Trace.collection.name, key: Trace::RELEASES_INDEX.stringify_keys }]
  end

  # Every index for /stats/indexes (or a collection's), with its size and how often queries have used it since the
  # server last started ($indexStats). keep says why an index mustn't be dropped, if it mustn't. unused means it could be
  # dropped, so it's never a TTL index (used by MongoDB's TTL monitor rather than by queries), a unique one (refusing
  # a duplicate on write doesn't count as a use) or one to keep
  def index_stats(only_collection = nil)
    db = Mongoid.default_client.database
    names = only_collection ? [only_collection] & db.collection_names : db.collection_names.reject { |name| name.start_with?('system.') }.sort
    names.flat_map do |name|
      collection = db[name]
      sizes = db.command(collStats: name).first['indexSizes'] || {}
      usage = collection.aggregate([{ '$indexStats' => {} }]).to_a.to_h { |s| [s['name'], s['accesses']] }
      indexes = collection.indexes.to_a
      indexes.map do |index|
        accesses = usage[index['name']] || {}
        ttl = index['expireAfterSeconds']
        keep = index_keep_reason(name, index, indexes)
        { collection: name, name: index['name'], key: index['key'], unique: index['unique'], partial: index['partialFilterExpression'],
          ttl: ttl, size: sizes[index['name']] || 0, ops: accesses['ops'] || 0, since: accesses['since'], keep: keep,
          unused: (accesses['ops'] || 0).zero? && index['name'] != '_id_' && ttl.nil? && !index['unique'] && keep.nil? }
      end
    end
  end

  # Why an index mustn't be dropped: code hints it, or it's the only plain index starting with the
  # fields of a $type-filtered one, which the planner can't use for plain queries on those fields
  def index_keep_reason(collection_name, index, indexes)
    return t('helpers.stats_helper.hinted_by_code') if hinted_indexes.any? do |hinted|
      hinted[:collection] == collection_name && (hinted[:name] == index['name'] || hinted[:key] == index['key'].to_h)
    end
    return if index['partialFilterExpression']

    plain = indexes.reject { |other| other['partialFilterExpression'] }
    starts_with = ->(candidate, fields) { candidate['key'].keys.first(fields.size) == fields }
    t('helpers.stats_helper.beside_filtered_index') if indexes.any? do |filtered|
      fields = filtered['key'].keys
      filtered['partialFilterExpression'] && starts_with.(index, fields) && plain.one? { |other| starts_with.(other, fields) }
    end
  end

  # How long a TTL index keeps documents, from its expireAfterSeconds
  def ttl_duration(seconds)
    if seconds.zero?
      t('helpers.stats_helper.ttl_at_field_value')
    elsif seconds < 1.day
      t('helpers.stats_helper.ttl_hours', count: seconds / 1.hour)
    elsif seconds < 30.days
      t('helpers.stats_helper.ttl_days', count: seconds / 1.day)
    else
      t('helpers.stats_helper.ttl_months', count: seconds / 30.days, days: seconds / 1.day)
    end
  end

  def commit_url(commit)
    "https://github.com/symbiota-coop/dandelion/commit/#{commit}"
  end

  # A commit's short hash, linking to it on GitHub
  def commit_link(commit)
    %(<a target="_blank" href="#{ERB::Util.html_escape(commit_url(commit))}"><code>#{ERB::Util.html_escape(commit[0..6])}</code></a>).html_safe
  end

  # A compact age like 8m, 2h, 3d or 1y
  def short_time_ago(time)
    seconds = [Time.now - time, 0].max
    if seconds < 1.hour
      t('helpers.stats_helper.short_minutes', count: (seconds / 1.minute).floor)
    elsif seconds < 1.day
      t('helpers.stats_helper.short_hours', count: (seconds / 1.hour).floor)
    elsif seconds < 365.days
      t('helpers.stats_helper.short_days', count: (seconds / 1.day).floor)
    else
      t('helpers.stats_helper.short_years', count: (seconds / 365.days).floor)
    end
  end

  # The query string for a transaction: its name, and whether it's XHR when that's known
  def transaction_query(name, xhr)
    query = "name=#{CGI.escape(name)}"
    query += "&xhr=#{xhr ? 1 : 0}" unless xhr.nil?
    query
  end

  # Text (a transaction's name, a span's op or description), escaped, that can break after each slash or dot rather
  # than anywhere (GET /accounts/:id/ show_feedback, template. render), so it wraps cleanly in narrow table columns
  def wrap_at_separators(text)
    ERB::Util.html_escape(text).gsub(%r{[/.]}, '\\0<wbr>').html_safe
  end

  # Which section of /stats/transactions a transaction goes in: Search for the search page and its XHR requests
  # (above the searches they make), XHR, GET or POST, Jobs for background jobs (named by their class and method, not an
  # HTTP method and path), or Other HTTP (HEAD, PUT, DELETE and the like)
  def transaction_section(summary)
    method = summary[:name][/\A[A-Z]+(?= |\z)/]
    if summary[:name] == 'GET /search' then 'Search'
    elsif summary[:xhr] then 'XHR'
    elsif %w[GET POST].include?(method) then method
    elsif method then 'Other HTTP'
    else 'Jobs'
    end
  end

  # A duration in ms in the largest unit that keeps it above 1: 78 ms, 44.1 s, 12.5 min, 3.2 h
  def format_duration(ms)
    if ms < 1000 then t('helpers.stats_helper.duration_ms', value: ms.round)
    elsif ms < 60_000 then t('helpers.stats_helper.duration_s', value: (ms / 1000.0).round(1))
    elsif ms < 3_600_000 then t('helpers.stats_helper.duration_min', value: (ms / 60_000.0).round(1))
    else t('helpers.stats_helper.duration_h', value: (ms / 3_600_000.0).round(1))
    end
  end

  def sentry_span_entries
    sentry_span_source_files.flat_map do |file_path|
      sentry_spans_in_file(file_path)
    end.sort_by { |span| [span[:op].to_s, span[:file], span[:line]] }
  end

  def sentry_span_source_files
    root_path = Padrino.root.to_s
    # Dir.glob skips hidden directories (like .git)
    ignored_dirs = %w[log tmp vendor node_modules public]

    Dir.glob('**/*.{rb,erb,rake}', base: root_path).filter_map do |path|
      next if path.split('/').intersect?(ignored_dirs)

      file_path = File.join(root_path, path)
      file_path if File.file?(file_path)
    end
  end

  def sentry_spans_in_file(file_path)
    lines = File.readlines(file_path)
    relative_path = file_path.sub("#{Padrino.root}/", '')

    lines.each_with_index.filter_map do |line, index|
      next unless sentry_span_creation_line?(line)

      snippet = lines[index, 8].join
      {
        file: relative_path,
        line: index + 1,
        op: sentry_span_keyword_value(snippet, 'op'),
        description: sentry_span_keyword_value(snippet, 'description')
      }
    end
  rescue StandardError => e
    ErrorReporting.capture_exception(e, context: { file: file_path })
    []
  end

  def sentry_span_creation_line?(line)
    line.match?(/(?:\A|[=\s(])Sentry\.(?:with_child_span|start_span|start_transaction)\s*\(/) ||
      line.match?(/(?:\A|[=\s])\w+\.start_child\(/)
  end

  def sentry_span_keyword_value(snippet, keyword)
    match = snippet.match(/#{Regexp.escape(keyword)}:\s*(?<value>(?:"(?:\\"|[^"])*")|(?:'(?:\\'|[^'])*')|[^,\n]+)/)
    return unless match

    value = match[:value].strip
    value = value.sub(/\s*\)\s*do(?:\s*\|.*)?\z/, '')
    if (value.start_with?("'") && value.end_with?("'")) || (value.start_with?('"') && value.end_with?('"'))
      value[1..-2]
    else
      value
    end
  end

  # What /stats/packages shows in a package's major, minor and patch columns: the version to upgrade to, :check where
  # there's none, or nil for a blank. nil altogether when its versions aren't known (PackageVersions' available_versions)
  def version_bump_cells(current_version, version_strings) # rubocop:disable Metrics/PerceivedComplexity -- the major, minor and patch columns each depend on the ones before
    return nil if version_strings.nil? || version_strings.empty?

    current = Gem::Version.new(current_version)
    versions = version_strings.filter_map do |version|
      [version, Gem::Version.new(version)]
    rescue ArgumentError
      nil
    end
    return nil if versions.empty?

    major, minor = current.segments[0], current.segments[1] || 0

    major_bump = versions.select { |_, version| version.segments[0] > major }.max_by(&:last)&.first
    latest_same_major = versions.select { |_, version| version.segments[0] == major }.max_by(&:last)
    minor_bump = if latest_same_major && latest_same_major.last > current && (latest_same_major.last.segments[1] || 0) > minor
                   latest_same_major.first
                 end

    latest_same_minor = versions.select do |_, version|
      version.segments[0] == major && (version.segments[1] || 0) == minor
    end.max_by(&:last)
    patch_bump = latest_same_minor.first if latest_same_minor && latest_same_minor.last > current

    check = :check
    return [check, check, check] unless major_bump || minor_bump || patch_bump
    return [major_bump, nil, nil] if major_bump
    return [check, minor_bump, nil] if minor_bump

    [check, check, patch_bump]
  rescue ArgumentError
    nil
  end

  # Colours for a doughnut's segments: the hue of --theme-500 turned evenly round the wheel at a fixed, soft
  # oklch lightness and chroma (near the old #57B98C), so every segment has the same weight. They're CSS, so
  # resolve them in the browser with cssColor
  def chart_colors(count)
    count.times.map do |i|
      degrees = (i.to_f / (count - 1)) * (360 - (360 / count))
      degrees.finite? ? "oklch(from var(--theme-500) 0.71 0.11 calc(h + #{degrees.round(2)}))" : 'var(--bs-gray-200)'
    end
  end

  # The first of each month from months_ago months ago to this one, in UTC
  def chart_months(months_ago)
    earliest = months_ago.months.ago.to_date
    months = [Date.new(earliest.year, earliest.month, 1)]
    months << (months.last + 1.month) while months.last < Date.new(Time.now.utc.to_date.year, Time.now.utc.to_date.month, 1)
    months
  end

  # How many of countable (a criteria) were created in each month from months_ago months ago, labelled "May 2026", for
  # the chart partial: one aggregation, starting from months_ago rather than scanning the whole collection
  def monthly_counts(countable, months_ago: 12)
    months = chart_months(months_ago)
    criteria = countable.and(:created_at.gte => months.first, :created_at.lt => months.last + 1.month)
    results = criteria.collection.aggregate([
      { '$match' => criteria.selector },
      { '$group' => {
        '_id' => { 'year' => { '$year' => '$created_at' }, 'month' => { '$month' => '$created_at' } },
        'count' => { '$sum' => 1 }
      } }
    ]).to_a
    counts = Hash.new(0)
    results.each { |doc| counts[Date.new(doc['_id']['year'], doc['_id']['month'], 1)] = doc['count'] }
    months.to_h { |month| ["#{Date::MONTHNAMES[month.month]} #{month.year}", counts[month]] }
  end

  # For each of the last 24 months, the events the lead organisation made as a percentage of everyone else's (0 when
  # either made none), for /stats/charts
  def lead_organisation_share_by_month
    organisation_id = Organisation.lead.id
    chart_months(24).to_h do |month|
      start_time = month.to_time.utc
      end_time = (month + 1.month).to_time.utc
      in_month = Event.and(:created_at.gte => start_time, :created_at.lt => end_time)
      lead = in_month.and(organisation_id: organisation_id).count
      other = in_month.and(:organisation_id.ne => organisation_id).count
      ["#{Date::MONTHNAMES[month.month]} #{month.year}", lead.zero? || other.zero? ? 0 : (100 * (lead.to_f / other)).round]
    end
  end

  # For each of the last 24 months, how many organisations had an order with a value on one of their events, for
  # /stats/charts
  def active_organisations_by_month
    chart_months(24).to_h do |month|
      start_time = month.to_time.utc
      end_time = (month + 1.month).to_time.utc
      event_ids = Order.and(:created_at.gte => start_time, :created_at.lt => end_time, :value.ne => nil).pluck(:event_id)
      organisation_ids = Event.and(:id.in => event_ids).pluck(:organisation_id)
      ["#{Date::MONTHNAMES[month.month]} #{month.year}", Organisation.and(:id.in => organisation_ids).count]
    end
  end
end
