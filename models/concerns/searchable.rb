module Searchable
  extend ActiveSupport::Concern

  # Hard cap on vector-enhanced search; beyond this we run text-only Atlas Search instead.
  VECTOR_EMBEDDING_TIMEOUT_SECONDS = 1.0
  VECTOR_AGGREGATE_MAX_TIME_MS = 1_000
  # The field holding OpenRouter embeddings (see OpenRouter::EMBEDDING_DEFAULTS) and the Atlas Vector Search index on it
  EMBEDDING_FIELD = 'voyage_embedding'.freeze
  VECTOR_INDEX = 'voyage_vector_index'.freeze
  # How long a search's embedding is kept, for the same words searched for again (or the next page of their results)
  QUERY_EMBEDDING_TTL = 30.days
  # Atlas Search (mongot) timeout. Distinct from MongoDB MaxTimeMSExpired (code 50).
  MONGOT_TIMEOUT_CODE = 65_160

  APOSTROPHES = %w[' ’ ‘ ʼ ＇ ′ ´].freeze
  APOSTROPHE_VARIANTS = Regexp.union(APOSTROPHES)
  APOSTROPHE_CHAR_CLASS = "[#{APOSTROPHES.map { |ch| Regexp.escape(ch) }.join}]".freeze
  RANGE_OPERATORS = %w[$gt $gte $lt $lte].freeze
  # most_words: the query's words count if they have this many letters or more (or, when none do, the longest count).
  # Shorter ones only score: "the" is in most records, and as the start of a word matches "Theresa" too
  COUNTED_WORD_LENGTH = 4
  # most_words: the share of the counted words that must match, rounded up (all of 1 or 2, 2 of 3, 3 of 4, 4 of 6...),
  # like Elasticsearch's minimum_should_match, so a typo in a longer query doesn't empty the list
  REQUIRED_WORDS_SHARE = 2/3r
  # most_words: a word may be one letter out for each of these lengths it reaches (as Elasticsearch's AUTO fuzziness):
  # one from 5 letters, two from 6 ("steven" finds "stephen"). A shorter word is one letter from too many others
  FUZZY_WORD_LENGTHS = [5, 6].freeze
  # A letter or digit, but not an apostrophe: Ruby counts ʼ (U+02BC) as a letter
  LETTER_OR_DIGIT = "(?:(?!#{APOSTROPHE_CHAR_CLASS})[[:alnum:]])".freeze
  # A letter, digit or underscore: the standard analyzer (Unicode word breaks) doesn't split a word at an underscore, so
  # a username like damp_resonance_8 is one token, which neither damp nor resonance matches
  WORD_CHAR = "(?:#{LETTER_OR_DIGIT}|_)".freeze
  # most_words: a word as Atlas's standard analyzer splits them, roughly (as AtlasChecks::SAMPLE_TOKEN): on anything but
  # letters, digits and underscores, and apostrophes and full stops within a word (so "circle,trees" is two words, and
  # damp_resonance_8 and Mr.Smith one each), starting and ending with a letter, digit or underscore
  # ('trees' is trees)
  SEARCH_WORD = /#{WORD_CHAR}(?:(?:#{WORD_CHAR}|#{APOSTROPHE_CHAR_CLASS}|\.)*#{WORD_CHAR})?/
  # most_words: where a word starts, for a regex that both Ruby and MongoDB (PCRE) run: not after a letter, digit or
  # underscore, nor after one and a full stop (Mr.Smith is one word). (?-i:) because under the i flag Ruby lets one
  # character match its longer foldings (ß as ss), so a class before the \. has no fixed length and, in a pattern or text
  # that isn't ASCII, raises "invalid pattern in look-behind". \p{} because MongoDB's [[:alnum:]] is only ASCII
  WORD_START = '(?-i:(?<![\p{L}\p{M}\p{Nd}_])(?<![\p{L}\p{M}\p{Nd}_]\.))'.freeze

  class << self
    attr_writer :query_embedding_cache

    def query_embedding_cache
      @query_embedding_cache ||= RedisCache.store
    end

    # The embedding of what someone searched for, from Redis if it's been searched for lately, as asking OpenRouter takes
    # about 0.4s. The words are kept only as a digest, with the model and dimensions, so changing either starts afresh.
    # Nil, and not kept, if OpenRouter fails or is slow
    def query_embedding(query)
      words = query.squish.downcase
      key = "query-embedding:#{Digest::SHA256.hexdigest([*OpenRouter::EMBEDDING_DEFAULTS.values_at(:model, :dimensions), words].join(':'))}"
      cached = query_embedding_cache.read(key)
      return cached if cached

      embedding = OpenRouter.embedding(query, input_type: 'search_query', timeout: VECTOR_EMBEDDING_TIMEOUT_SECONDS)
      query_embedding_cache.write(key, embedding, expires_in: QUERY_EMBEDDING_TTL) if embedding.present?
      embedding
    rescue StandardError # rubocop:disable Dandelion/SwallowedError -- search goes on by text when the embedding can't be had (OpenRouter down or slow), which would otherwise report on every search; /stats/atlas checks vector search works
      nil
    end
  end

  class_methods do
    def search(query, scope = all, child_scope: nil, limit: nil, build_records: false, phrase_boost: 1, fuzzy_text: false, autocomplete: autocomplete_fields, vector_weight: nil, query_vector: nil, regex_search: Padrino.env != :production, pipeline_metadata: nil, emails: false, most_words: false)
      return none if query.blank?
      return none if query.length < 3 || query.length > 200

      # If child_scope is provided, filter scope to only include records that have IDs in that relationship
      # Derives the foreign key field name from the model (e.g., Account -> :account_id)
      if child_scope
        foreign_key = :"#{to_s.underscore}_id"
        scope = scope.and(:id.in => child_scope.pluck(foreign_key))
      end

      # Email is searched only for callers whose viewer can see the emails (emails: true), so that an email, or fragments
      # of one, can't find whose it is. Without it an email finds nothing, rather than those whose name or username its
      # first word starts (autocomplete), which would point a guessed email at its owner
      searched_fields = emails ? search_fields : search_fields - %w[email]
      return emails ? scope.and(email: query) : none if search_fields.include?('email') && query.match?(EMAIL_REGEX)

      # most_words: most of the query's words that count (significant_words) must match (required_word_count), each in
      # any searched field or as the start of a word in an autocomplete field, so "circle of trees" doesn't find all that
      # "of", or "circle" alone, would, while a typo in a longer query doesn't empty the list
      words = most_words ? significant_words(query) : []

      return regex_search_results(scope, query, words, searched_fields, limit) if regex_search

      query = query.strip
      filters, vector_filters, remaining_selector = split_selector_for_atlas(scope.selector, vector_weight)
      should_clauses = text_search_clauses(query, searched_fields, autocomplete, phrase_boost: phrase_boost, fuzzy_text: fuzzy_text)
      word_clauses = words.map { |word| word_clause(word, searched_fields, autocomplete, fuzzy_text) }
      # Atlas $search spec (passed as the stage body for $search)
      search_spec = { index: to_s.underscore.pluralize, compound: text_search_compound(should_clauses, word_clauses, filters) }

      suffix_stages = search_suffix_stages(remaining_selector, limit, build_records)
      text_pipeline = text_search_stages(search_spec) + suffix_stages
      query_vector = search_query_vector(query, vector_weight, query_vector)
      fusion_pipeline = [rank_fusion_stage(search_spec, query_vector, vector_weight, vector_filters, limit)] + suffix_stages if query_vector

      documents = Sentry.with_child_span(op: 'search.query', description: 'Atlas Search') do |span|
        span&.set_data('search.model', name)
        span&.set_data('search.limit', limit) if limit
        span&.set_data('search.build_records', build_records)
        span&.set_data('search.fuzzy_text', fuzzy_text)

        found, pipeline_label = run_atlas_search(text_pipeline, fusion_pipeline)

        pipeline_metadata[:pipeline] = pipeline_label if pipeline_metadata
        span&.set_data('search.pipeline', pipeline_label)
        span&.set_data('search.result_count', found.length)

        found
      end

      build_records ? records_from_documents(documents) : documents.map { |doc| { id: doc[:_id] } }
    end

    def search_fields
      raise NotImplementedError, "#{self} must implement search_fields class method"
    end

    # Fields the model's Atlas Search index also maps as autocomplete, which searches then match by the start of a word
    # (search's autocomplete:). None unless the model names them
    def autocomplete_fields
      []
    end

    def atlas_search_timeout?(error)
      error.max_time_ms_expired? || error.code == MONGOT_TIMEOUT_CODE
    end

    def search_regex(text)
      /#{Regexp.escape(text).gsub(APOSTROPHE_VARIANTS, APOSTROPHE_CHAR_CLASS)}/i
    end

    def word_start_regex(word)
      /#{WORD_START}#{search_regex(word).source}/i
    end

    def significant_words(query)
      words = query.scan(SEARCH_WORD).uniq(&:downcase)
      counted_length = [COUNTED_WORD_LENGTH, words.map { |word| letter_count(word) }.max.to_i].min
      words.select { |word| letter_count(word) >= counted_length }
    end

    def letter_count(word)
      word.scan(/#{LETTER_OR_DIGIT}/o).length
    end

    def fuzzy_edits(word)
      FUZZY_WORD_LENGTHS.count { |length| letter_count(word) >= length }
    end

    def required_word_count(word_count)
      (word_count * REQUIRED_WORDS_SHARE).ceil
    end

    # The regex search's version of the Atlas one: records with any of the words, then those with enough of them, each
    # word matching at the start of a word, as Atlas's whole words and autocomplete's word starts do ("bath" isn't in
    # "Sabbath", nor resonance in damp_resonance_8 or Smith in Mr.Smith)
    def regex_word_search(scope, words, fields)
      regexes = words.map { |word| word_start_regex(word) }
      candidates = scope.and('$or': regexes.flat_map { |regex| fields.map { |field| { field => regex } } })
      ids = candidates.pluck(:id, *fields).filter_map do |id, *values|
        text = values.flatten.compact.join(' ')
        id if regexes.count { |regex| text.match?(regex) } >= required_word_count(words.length)
      end
      scope.and(:id.in => ids)
    end

    # A word matches if any searched field has it (fuzzily, if fuzzy and the word is long enough: fuzzy_edits), or an
    # autocomplete field has a word it starts
    def word_clause(word, paths, autocomplete, fuzzy)
      edits = fuzzy ? fuzzy_edits(word) : 0
      alternatives = apostrophe_variants(word).flat_map do |variant|
        text = { query: variant, path: paths }
        text[:fuzzy] = { maxEdits: edits, prefixLength: 2 } if edits.positive?
        [{ text: text }] + Array(autocomplete).map { |path| { autocomplete: { query: variant, path: path } } }
      end
      { compound: { should: alternatives, minimumShouldMatch: 1 } }
    end

    def apostrophe_variants(query)
      return [query] unless query.match?(APOSTROPHE_VARIANTS)

      ([query] + APOSTROPHES.map { |ch| query.gsub(APOSTROPHE_VARIANTS, ch) }).uniq
    end

    def atlas_search_filter_for_selector(selector)
      return nil unless selector.is_a?(Hash) && selector.any?

      filters = selector.map do |field, value|
        atlas_search_filter_for_selector_entry(field, value)
      end
      return nil if filters.any?(&:nil?)

      filters.length == 1 ? filters.first : { compound: { filter: filters } }
    end

    def atlas_search_filter_for_selector_entry(field, value)
      case field.to_s
      when '$and'
        atlas_search_compound_filter(value, :filter)
      when '$or'
        atlas_search_compound_filter(value, :should)
      else
        atlas_search_leaf_filter(field, value)
      end
    end

    def atlas_search_compound_filter(branches, clause)
      return nil unless branches.is_a?(Array) && branches.any?

      filters = branches.map { |branch| atlas_search_filter_for_selector(branch) }
      return nil if filters.any?(&:nil?)

      compound = { clause => filters }
      compound[:minimumShouldMatch] = 1 if clause == :should
      { compound: compound }
    end

    def atlas_search_leaf_filter(field, value)
      return nil if value.nil? || field.to_s.start_with?('$')

      if value.is_a?(Hash)
        atlas_search_range_filter(field, value)
      else
        { equals: { path: field.to_s, value: value } }
      end
    end

    def atlas_search_range_filter(field, value)
      range_values = search_range_values(value)
      return nil unless range_values

      { range: { path: field.to_s }.merge(range_values) }
    end

    def vector_search_leaf_filter(field, value)
      if value.is_a?(Hash)
        vector_search_range_filter(field, value)
      else
        { field => value }
      end
    end

    def vector_search_range_filter(field, value)
      range_values = search_range_values(value, preserve_operator_keys: true)
      return nil unless range_values

      { field => range_values }
    end

    def search_range_values(value, preserve_operator_keys: false)
      return nil if value.empty?

      range_values = {}
      normalized_range_values = {}
      value.each do |operator, operand|
        operator_name = operator.to_s
        return nil unless RANGE_OPERATORS.include?(operator_name)

        normalized_operator = operator_name.delete_prefix('$').to_sym
        normalized_range_values[normalized_operator] = operand
        range_values[preserve_operator_keys ? operator : normalized_operator] = operand
      end

      lower_bound = normalized_range_values[:gt] || normalized_range_values[:gte]
      upper_bound = normalized_range_values[:lt] || normalized_range_values[:lte]
      return nil if lower_bound && upper_bound && lower_bound >= upper_bound

      range_values
    end

    private

    # The search outside production, whose MongoDB has no Atlas Search
    def regex_search_results(scope, query, words, fields, limit)
      results = if words.any?
                  regex_word_search(scope, words, fields)
                else
                  scope.and('$or': fields.map { |field| { field => search_regex(query) } })
                end
      limit ? results.limit(limit) : results
    end

    # A scope's selector as the conditions Atlas can handle, as filters for $search and for $vectorSearch, and the rest,
    # left for a $match after them
    def split_selector_for_atlas(selector, vector_weight)
      search_filters = []
      vector_filters = []
      remaining_selector = {}

      selector.each do |field, value|
        # Push simple boolean combinations into Atlas Search when every branch has
        # equivalent Search semantics. Unsupported branches remain in $match.
        if field.to_s.start_with?('$')
          search_filter = atlas_search_filter_for_selector({ field => value }) unless vector_weight&.positive?
        else
          # Skip null checks - Atlas Search equals filter doesn't handle null properly
          # Leave them to the $match stage instead (atlas_search_leaf_filter gives none), where MongoDB can properly
          # distinguish between missing fields and fields explicitly set to null
          search_filter = atlas_search_leaf_filter(field, value)
          vector_filter = vector_search_leaf_filter(field, value) if search_filter
        end

        if search_filter
          search_filters << search_filter
          vector_filters << vector_filter if vector_filter
        else
          remaining_selector[field] = value
        end
      end

      [search_filters, vector_filters, remaining_selector]
    end

    # The clauses a record matches the whole query by: the phrase, the text fuzzily, and the start of a word
    def text_search_clauses(query, paths, autocomplete, phrase_boost:, fuzzy_text:)
      query_variants = apostrophe_variants(query)

      clauses = query_variants.map do |variant|
        { phrase: { query: variant, path: paths, score: { boost: { value: phrase_boost } } } }
      end
      if fuzzy_text
        clauses.concat(query_variants.map do |variant|
          { text: { query: variant, path: paths, fuzzy: { maxEdits: 2, prefixLength: 2 } } }
        end)
      end
      # autocomplete (autocomplete_fields unless given): fields the model's Atlas Search index also maps as autocomplete
      # (edge n-grams), so the start of a word in any of them matches ("Alek" finds Aleksandra), with a clause each as
      # the operator takes one path. Not fuzzy: that scored near misses ("Alesya" for "Aleks") as high as real prefixes
      Array(autocomplete).each do |path|
        clauses.concat(query_variants.map do |variant|
          { autocomplete: { query: variant, path: path } }
        end)
      end
      clauses
    end

    # With words to match (most_words) the should clauses only score: the words decide what matches
    def text_search_compound(should_clauses, word_clauses, filters)
      compound = { should: should_clauses, filter: filters, minimumShouldMatch: word_clauses.any? ? 0 : 1 }
      if word_clauses.any?
        compound[:must] = [{ compound: { should: word_clauses, minimumShouldMatch: required_word_count(word_clauses.length) } }]
      end
      compound
    end

    def text_search_stages(search_spec)
      [
        { '$search': search_spec },
        { '$addFields': { score: { '$meta': 'searchScore' } } }
      ]
    end

    # The stages after a text or a vector search: the conditions Atlas couldn't handle, the limit and the fields needed
    def search_suffix_stages(remaining_selector, limit, build_records)
      stages = []
      stages << { '$match': remaining_selector } if remaining_selector.any?
      stages << { '$limit': limit } if limit
      stages << { '$unset' => [EMBEDDING_FIELD] } if build_records && fields.key?(EMBEDDING_FIELD)
      stages << { '$project': { _id: 1 } } unless build_records
      stages
    end

    # Vector search when asked for and the model has embeddings, with the query's embedding unless given one
    # (query_vector: /stats/atlas searches with a stored event's). Nil means searching by text only
    def search_query_vector(query, vector_weight, query_vector)
      return unless vector_weight&.positive? && fields.key?(EMBEDDING_FIELD)

      query_vector || Searchable.query_embedding(query)
    end

    # A vector and a text search, each by its weight
    def rank_fusion_stage(search_spec, query_vector, vector_weight, vector_filters, limit)
      fetch_limit = limit ? limit * 2 : 100

      {
        '$rankFusion': {
          input: {
            pipelines: {
              vectorPipeline: [
                { '$vectorSearch': vector_search_spec(query_vector, vector_filters, fetch_limit) }
              ],
              textPipeline: [
                { '$search': search_spec },
                { '$limit': fetch_limit }
              ]
            }
          },
          combination: {
            weights: {
              vectorPipeline: vector_weight,
              textPipeline: 1 - vector_weight
            }
          }
        }
      }
    end

    def vector_search_spec(query_vector, filters, limit)
      # exact compares the query with every vector the filter leaves (about 1,000 of 19,500 events, Dec 2026) rather
      # than going through the index's graph of them all, which MongoDB says is slow when a filter excludes 90% or
      # more: 17 of 58 searches took over half a second. It suits up to about 10,000 vectors
      spec = {
        index: VECTOR_INDEX,
        path: EMBEDDING_FIELD,
        queryVector: query_vector,
        exact: true,
        limit: limit
      }
      spec[:filter] = filters.one? ? filters.first : { '$and' => filters } if filters.any?
      spec
    end

    # The documents found, and which pipeline found them: vector if there's a fusion pipeline, text if not, or
    # text_fallback when the fusion one timed out, so the text one was run instead
    def run_atlas_search(text_pipeline, fusion_pipeline)
      return [collection.aggregate(text_pipeline).to_a, 'text'] unless fusion_pipeline

      begin
        [collection.aggregate(fusion_pipeline, max_time_ms: VECTOR_AGGREGATE_MAX_TIME_MS).to_a, 'vector']
      rescue Mongo::Error::OperationFailure => e
        raise unless atlas_search_timeout?(e)

        [collection.aggregate(text_pipeline).to_a, 'text_fallback']
      end
    end

    def records_from_documents(documents)
      # instantiate (not new) so the records count as saved, like a query's, and their associations query the database
      documents.map do |hash|
        instantiate(hash.select { |k, _v| fields.keys.include?(k.to_s) })
      end
    end
  end
end
