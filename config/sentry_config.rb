module ErrorReporting
  module_function

  def capture_exception(exception, context: nil, tags: nil)
    return if exception.nil?

    Sentry.with_scope do |scope|
      scope.set_context('additional', context) if context.present?
      scope.set_tags(tags) if tags.present?
      Sentry.capture_exception(exception) # rubocop:disable Dandelion/ErrorReporting -- this is ErrorReporting.capture_exception, which the cop points to
    end
  end
end

# Every request is traced and saved to Mongo (see before_send_transaction below), and viewed at /stats/transactions
# and /stats/traces. Only errors and logs are sent to Sentry, never transactions.

# Sentry filters the top-level keys of a request's body and query only, so the fields of a form's model (organisation[stripe_sk],
# gathering[stripe_sk], organisation[mailgun_api_key]...) would reach it. This filters them at every depth, with
# Sentry's own denylist plus our keys it misses: stripe_sk, and sign_in_code, a live code that signs in as its account
# for an hour if the request errors before redeeming it (and code, discount_code..., but not postcode)
module SentryRequestScrubber
  module_function

  FILTERED = Sentry::DataCollection::KeyValueCollection::FILTERED_VALUE
  SENSITIVE_TERMS = Sentry::DataCollection::KeyValueCollection::SENSITIVE_DENY_LIST
  OUR_SENSITIVE_KEYS = /(\A|_)(sk|code)\z/

  def scrub(event)
    request = event.respond_to?(:request) ? event.request : nil
    if request.is_a?(Sentry::RequestInterface)
      request.data = scrub_value(request.data)
      request.query_string = scrub_value(request.query_string)
    end
    event
  end

  def scrub_value(value)
    case value
    when Hash
      value.to_h { |key, v| [key, sensitive?(key) ? FILTERED : scrub_value(v)] }
    when Array
      value.map { |v| scrub_value(v) }
    else
      value
    end
  end

  def sensitive?(key)
    key = key.to_s.downcase
    SENSITIVE_TERMS.any? { |term| key.include?(term) } || key.match?(OUR_SENSITIVE_KEYS)
  end
end

# Discards everything, so development can trace (which Sentry only does with a DSN) without sending anything
class SentryNullTransport < Sentry::Transport
  def send_envelope(_envelope); end
end

Sentry.init do |config|
  config.dsn = ENV['SENTRY_DSN']
  if !config.dsn && Padrino.env == :development
    config.dsn = 'http://development@localhost/0'
    config.transport.transport_class = SentryNullTransport
  end
  config.environment = ENV['RACK_ENV']
  if (commit = ENV['RENDER_GIT_COMMIT'])
    config.release = commit
  end

  # Collect everything (user, cookies, headers, bodies, query strings), less the SDK's denylist of sensitive keys:
  # what send_default_pii = true gave before it was deprecated. Logs are on by default
  config.data_collection = Sentry::DataCollection.new
  # Outgoing HTTP requests (Stripe, Google...) become http.client spans, so the time spent waiting on them shows in
  # traces. Their query strings are filtered in Trace.compact_spans
  config.enabled_patches = %i[logger http]
  # Without adding our sentry-trace and baggage headers to those requests: nothing they call reports to us
  config.trace_propagation_targets = []
  config.traces_sample_rate = 1.0
  # Keep every transaction, whatever its status. Sentry drops redirects and some 4xx by default, which would lose
  # nearly every form POST (they redirect when they succeed)
  config.trace_ignore_status_codes = []
  # Otherwise Sentry is sent a count of the transactions before_send_transaction drops, which is all of them
  config.send_client_reports = false

  # Saves each request to the traces collection, and returns nil so nothing is sent to Sentry.
  # Requests that matched no route (static files and unknown paths) are still named by their URL,
  # so they aren't saved; a 404 from inside a route is. Nor are Render's health checks.
  config.before_send_transaction = lambda do |event, _hint|
    next if event.transaction_info&.dig(:source) == :url || event.transaction == 'GET /health'

    begin
      Trace.create_from_sentry_transaction(event)
    rescue StandardError => e
      ErrorReporting.capture_exception(e)
    end
    nil
  end

  config.before_send = lambda do |event, hint|
    SentryRequestScrubber.scrub(event)
    exception = hint[:exception]
    next event unless exception

    error_type = exception.class.name
    error_message = exception.message.to_s
    should_ignore = [
      %w[Sinatra::NotFound SignalException].include?(error_type),
      error_type == 'Sinatra::BadRequest' && error_message.include?('invalid %-encoding'),
      error_type == 'Sinatra::BadRequest' && error_message.include?('Invalid multipart/form-data: EOFError'),
      error_type == 'Sinatra::BadRequest' && error_message.include?('Invalid multipart/form-data: Rack::Multipart::EmptyContentError'),
      error_type == 'ThreadError' && error_message.include?("can't be called from trap context"),
      error_type == 'Mongoid::Errors::Validations' && error_message.include?('Ticket type is full'),
      error_type == 'Mongoid::Errors::Validations' && error_message.include?('Ticket type is not available as sales have ended'),
      error_type == 'Errno::EIO' && error_message.include?('Input/output error'),
      error_type == 'Encoding::CompatibilityError' && error_message.include?('invalid byte sequence in UTF-8'),
      error_type == 'Faraday::ServerError' && error_message.match?(/status 50[023]/) &&
        error_message.match?(/bsky\.(social|app)|public\.api\.bsky\.app/),
      # Bluesky's rate limits: the nightly Event.sync_atproto publishes or updates the events these jobs missed
      error_type == 'Faraday::TooManyRequestsError' && error_message.match?(/bsky\.(social|app)|public\.api\.bsky\.app/)
    ].any?

    should_ignore ? nil : event
  end
end

unless defined?(SentryMongoCommandSubscriber)
  class SentryMongoCommandSubscriber
    SPAN_ORIGIN = 'auto.db.mongo'.freeze

    def initialize
      @spans = {}
      @mutex = Mutex.new
    end

    def started(event)
      return unless Sentry.initialized?
      return if collection_for(event) == 'traces'

      parent_span = Sentry.get_current_scope&.get_span
      return unless parent_span

      span = parent_span.start_child(
        op: 'db.query',
        description: description_for(event),
        origin: SPAN_ORIGIN
      )
      record_common_data(span, event)

      @mutex.synchronize { @spans[span_key(event)] = span }
    end

    def succeeded(event)
      finish(event, 'ok')
    end

    def failed(event)
      finish(event, 'internal_error') do |span|
        span.set_data('db.mongo.failure', event.message)
      end
    end

    private

    def finish(event, status)
      span = @mutex.synchronize { @spans.delete(span_key(event)) }
      return unless span

      span.set_status(status)
      span.set_data('db.duration_ms', (event.duration.to_f * 1000).round(2))
      yield(span) if block_given?
      span.finish(end_timestamp: span.start_timestamp + event.duration.to_f)
    end

    def record_common_data(span, event)
      span.set_data(Sentry::Span::DataConventions::DB_SYSTEM, 'mongodb')
      span.set_data(Sentry::Span::DataConventions::DB_NAME, event.database_name)
      span.set_data('db.operation', event.command_name)

      collection = collection_for(event)
      span.set_data('db.collection.name', collection) if collection
    end

    def description_for(event)
      collection = collection_for(event)
      parts = [event.command_name]
      parts << collection if collection
      parts.join(' ')
    end

    def collection_for(event)
      command = event.command
      value = command['collection'] || command[:collection] || command[event.command_name] || command[event.command_name.to_sym]
      return if value.nil? || value == 1
      return if defined?(BSON::Int64) && value.is_a?(BSON::Int64)
      return if value.is_a?(Numeric)

      value.to_s
    end

    def span_key(event)
      [event.operation_id, event.request_id, event.address.to_s]
    end
  end
end

if defined?(Mongo::Monitoring) && !defined?(SENTRY_MONGO_COMMAND_SUBSCRIBER)
  SENTRY_MONGO_COMMAND_SUBSCRIBER = SentryMongoCommandSubscriber.new
  Mongo::Monitoring::Global.subscribe(Mongo::Monitoring::COMMAND, SENTRY_MONGO_COMMAND_SUBSCRIBER)

  if defined?(Mongoid::Clients)
    Mongoid::Clients.clients.each_value do |client|
      client.subscribe(Mongo::Monitoring::COMMAND, SENTRY_MONGO_COMMAND_SUBSCRIBER)
    end
  end
end
