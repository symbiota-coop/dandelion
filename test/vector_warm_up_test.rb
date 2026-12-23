require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")

# The search that keeps the vector index in Atlas Search's memory. Atlas itself isn't here, so its search is recorded
class VectorWarmUpTest < ActiveSupport::TestCase
  VECTOR = [0.4, 0.5, 0.6].freeze

  # Runs a round with Mongo's aggregations faked, returning the pipelines it sent
  def pipelines_of_a_round(error: nil)
    pipelines = []
    aggregate = lambda do |pipeline, **|
      pipelines << pipeline
      raise error if error

      []
    end
    flunk_embedding = ->(*, **) { flunk 'asked OpenRouter for an embedding' }
    collection = Event.collection
    collection.stub(:aggregate, aggregate) do
      Event.stub(:collection, collection) do
        OpenRouter.stub(:embedding, flunk_embedding) { @out, = capture_io { VectorWarmUp.run } }
      end
    end
    pipelines
  end

  test 'a round searches the vector index with the embedding of an event that searches cover' do
    create_event(as: :event1)
    @event1.set(voyage_embedding: VECTOR)

    pipelines = pipelines_of_a_round

    assert_equal 1, pipelines.length
    vector_search = pipelines.first.first.dig(:$rankFusion, :input, :pipelines, :vectorPipeline, 0, :$vectorSearch)
    assert_equal Searchable::VECTOR_INDEX, vector_search[:index]
    assert_equal VECTOR, vector_search[:queryVector]
    assert_match(/\Avector warm-up: Event vector \d+ms\n\z/, @out)
  end

  test 'a round searches for nothing while no event has an embedding' do
    create_event(as: :event1)
    assert_includes Event.search_scope.pluck(:id), @event1.id

    assert_empty pipelines_of_a_round
  end

  test 'a round that fails is reported, not raised, so the next one still runs' do
    create_event(as: :event1)
    @event1.set(voyage_embedding: VECTOR)
    reported = []

    ErrorReporting.stub(:capture_exception, ->(error, **) { reported << error.message }) do
      assert_equal 1, pipelines_of_a_round(error: RuntimeError.new('Atlas is down')).length
    end

    assert_equal ['Atlas is down'], reported
  end

  test 'rounds are started in production only' do
    rounds = Queue.new
    VectorWarmUp.stub(:run, -> { rounds << true }) do
      assert_nil VectorWarmUp.start

      thread = Padrino.stub(:env, :production) { VectorWarmUp.start }
      assert_equal true, rounds.pop(timeout: 5)
      assert thread.alive?
    ensure
      thread&.kill
    end
  end
end
