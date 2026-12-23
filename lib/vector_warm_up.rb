# Keeps the vector search indexes in Atlas Search's memory (mongot's) with a small search every few minutes, from a thread
# in the worker (rake jobs:work). An index left alone drops out of it: on 23 December 2026 every vector search more than
# 20 minutes after the last took 0.9s or more, over half of them timing out (VECTOR_AGGREGATE_MAX_TIME_MS) and searching
# again by text alone, while nearly all those within 5 minutes took 0.25s or less
module VectorWarmUp
  # Still warm after gaps of 3 minutes, sometimes cold after 11
  INTERVAL = 5.minutes
  # As many results as /search asks for, so as many of the index's vectors are read
  LIMIT = 100
  # Records to pick from, as one just saved may have no embedding yet
  SAMPLE_SIZE = 5

  class << self
    # Only in production: development and the tests search without Atlas
    def start
      return unless Padrino.env == :production

      Thread.new do
        loop do
          run
          sleep INTERVAL
        end
      end
    end

    # A failure is reported rather than raised, so the next round still runs
    def run
      models.each { |model| warm(model) }
    rescue StandardError => e
      ErrorReporting.capture_exception(e)
    end

    private

    def models
      Mongoid.models.select { |model| model.include?(Searchable) && model.fields.key?(Searchable::EMBEDDING_FIELD) }
    end

    # Searches as /search does, but with the embedding of a random record that searches cover, so it asks OpenRouter for
    # nothing and reads a different part of the index each time
    def warm(model)
      record = model.and(:id.in => model.search_scope.pluck(:id).sample(SAMPLE_SIZE), Searchable::EMBEDDING_FIELD.to_sym.ne => nil)
                    .only(:_id, :name, Searchable::EMBEDDING_FIELD).first
      return unless record

      metadata = {}
      _, ms = ServerChecks.timed do
        model.search(record.name.first(200), model.search_scope, limit: LIMIT, phrase_boost: 1.5, fuzzy_text: true, vector_weight: 0.5,
                                                                 query_vector: record.send(Searchable::EMBEDDING_FIELD),
                                                                 regex_search: false, pipeline_metadata: metadata)
      end
      puts "vector warm-up: #{model.name} #{metadata[:pipeline]} #{ms}ms"
    end
  end
end
