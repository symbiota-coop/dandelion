require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")
require_relative 'helpers/atlas_search_helpers'
require_relative 'helpers/private_sessions_helpers'

# The whole aggregation pipelines Searchable sends to Atlas in production, which tests and development otherwise never
# send, as they search by regex. What the searches find is tested in search_test.rb
class SearchPipelinesTest < ActiveSupport::TestCase
  include AtlasSearchHelpers
  include PrivateSessionsHelpers

  EVENT_FIELDS = %w[name description location tag_names_cache].freeze
  ACCOUNT_FIELDS = %w[name name_transliterated username].freeze
  VECTOR = [0.1, 0.2, 0.3].freeze
  FROM = Time.utc(2026, 7, 4)
  TO = Time.utc(2026, 7, 5)

  # Searches a model on Atlas, returning the collection that recorded what was sent, and what the search returned.
  # The query's embedding is asked of OpenRouter, which answers with embedding
  def atlas_search(model, query, scope = model.unscoped, collection: CapturingCollection.new, embedding: VECTOR, **options)
    results = OpenRouter.stub(:embedding, embedding) do
      model.stub(:collection, collection) { model.search(query, scope, regex_search: false, **options) }
    end
    [collection, results]
  end

  # The one pipeline a search sends, checking that it sends just one, with these options to aggregate
  def pipeline_of(*, aggregate_options: {}, **)
    collection, = atlas_search(*, **)
    assert_equal 1, collection.pipelines.length
    assert_equal [aggregate_options], collection.kwargs_list
    collection.pipelines.first
  end

  def vector_pipeline_of(*, **)
    pipeline_of(*, aggregate_options: { max_time_ms: 1_000 }, **)
  end

  def phrase(query, path: EVENT_FIELDS, boost: 1)
    { phrase: { query: query, path: path, score: { boost: { value: boost } } } }
  end

  def text(query, path: EVENT_FIELDS, edits: 2)
    { text: { query: query, path: path, fuzzy: { maxEdits: edits, prefixLength: 2 } } }
  end

  def starts(query, path: 'name')
    { autocomplete: { query: query, path: path } }
  end

  def equals(path, value)
    { equals: { path: path, value: value } }
  end

  # The compound of a search for Sound among events, with these filters
  def sound_compound(*filters)
    { should: [phrase('Sound'), starts('Sound')], filter: filters, minimumShouldMatch: 1 }
  end

  def text_stages(compound, index: 'events')
    [{ '$search': { index: index, compound: compound } }, { '$addFields': { score: { '$meta': 'searchScore' } } }]
  end

  ONLY_IDS = { '$project': { _id: 1 } }.freeze

  def fusion_stage(compound, filter: nil, limit: 100, weights: { vectorPipeline: 0.5, textPipeline: 0.5 }, vector: VECTOR)
    vector_search = { index: 'voyage_vector_index', path: 'voyage_embedding', queryVector: vector, exact: true, limit: limit }
    vector_search[:filter] = filter if filter
    { '$rankFusion': {
      input: { pipelines: {
        vectorPipeline: [{ '$vectorSearch': vector_search }],
        textPipeline: [{ '$search': { index: 'events', compound: compound } }, { '$limit': limit }]
      } },
      combination: { weights: weights }
    } }
  end

  # ── Text searches ──

  test 'a plain search is for the phrase or the start of a word, and gets only ids' do
    assert_equal [*text_stages(sound_compound), ONLY_IDS], pipeline_of(Event, 'Sound')
  end

  test 'the query is searched for without the spaces around it' do
    assert_equal [*text_stages(sound_compound), ONLY_IDS], pipeline_of(Event, '  Sound ')
  end

  test 'a phrase boost, fuzzy text and other autocomplete fields change the clauses' do
    clauses = [phrase('sound bath', boost: 1.5), text('sound bath'), starts('sound bath'), starts('sound bath', path: 'location')]
    assert_equal [*text_stages({ should: clauses, filter: [], minimumShouldMatch: 1 }), ONLY_IDS],
                 pipeline_of(Event, 'sound bath', phrase_boost: 1.5, fuzzy_text: true, autocomplete: %w[name location])
  end

  test 'without autocomplete fields, given none or having none, only the phrase is searched for' do
    assert_equal [*text_stages({ should: [phrase('Sound')], filter: [], minimumShouldMatch: 1 }), ONLY_IDS],
                 pipeline_of(Event, 'Sound', autocomplete: nil)
    assert_equal [*text_stages({ should: [phrase('Sound', path: %w[answers response])], filter: [], minimumShouldMatch: 1 }, index: 'event_feedbacks'), ONLY_IDS],
                 pipeline_of(EventFeedback, 'Sound')
  end

  test 'a query with an apostrophe is searched for with each kind of apostrophe, in every clause' do
    variants = ["O'Neil", 'O’Neil', 'O‘Neil', 'OʼNeil', 'O＇Neil', 'O′Neil', 'O´Neil']
    clauses = variants.map { |variant| phrase(variant) } + variants.map { |variant| text(variant) } + variants.map { |variant| starts(variant) }
    assert_equal [*text_stages({ should: clauses, filter: [], minimumShouldMatch: 1 }), ONLY_IDS], pipeline_of(Event, "O'Neil", fuzzy_text: true)
  end

  test "a limit comes after the match, and building records leaves out the embedding rather than all but the id" do
    scope = Event.unscoped.and(deleted_at: nil)
    assert_equal [*text_stages(sound_compound), { '$match': { 'deleted_at' => nil } }, { '$limit': 5 }, ONLY_IDS],
                 pipeline_of(Event, 'Sound', scope, limit: 5)
    assert_equal [*text_stages(sound_compound), { '$match': { 'deleted_at' => nil } }, { '$limit': 5 }, { '$unset' => ['voyage_embedding'] }],
                 pipeline_of(Event, 'Sound', scope, limit: 5, build_records: true)
  end

  test 'building records of a model with no embedding leaves nothing out' do
    clauses = [phrase('Sound', path: ACCOUNT_FIELDS), starts('Sound', path: 'name'), starts('Sound', path: 'username')]
    assert_equal text_stages({ should: clauses, filter: [], minimumShouldMatch: 1 }, index: 'accounts'), pipeline_of(Account, 'Sound', build_records: true)
  end

  test 'emails are searched only when asked for' do
    [[{}, ACCOUNT_FIELDS], [{ emails: true }, %w[name name_transliterated email username]]].each do |options, fields|
      clauses = [phrase('Sound', path: fields), text('Sound', path: fields)]
      assert_equal [*text_stages({ should: clauses, filter: [], minimumShouldMatch: 1 }, index: 'accounts'), ONLY_IDS],
                   pipeline_of(Account, 'Sound', fuzzy_text: true, autocomplete: nil, **options)
    end
  end

  test 'a search for most words must match enough of them, and the other clauses only score' do
    words = [
      { compound: { should: [text('circle'), starts('circle')], minimumShouldMatch: 1 } },
      { compound: { should: [{ text: { query: 'tree', path: EVENT_FIELDS } }, starts('tree')], minimumShouldMatch: 1 } },
      { compound: { should: [text('dance', edits: 1), starts('dance')], minimumShouldMatch: 1 } }
    ]
    query = 'the circle of tree dance'
    compound = {
      should: [phrase(query, boost: 1.5), text(query), starts(query)],
      filter: [equals('secret', false)],
      minimumShouldMatch: 0,
      must: [{ compound: { should: words, minimumShouldMatch: 2 } }]
    }
    assert_equal [*text_stages(compound), { '$limit': 5 }, { '$unset' => ['voyage_embedding'] }],
                 pipeline_of(Event, query, Event.unscoped.and(secret: false), limit: 5, build_records: true, phrase_boost: 1.5, fuzzy_text: true, vector_weight: 0, most_words: true)
  end

  test 'a search for most words without fuzzy text matches them exactly, and one with no words is for the phrase' do
    word = { compound: { should: [{ text: { query: 'Sound', path: EVENT_FIELDS } }, starts('Sound')], minimumShouldMatch: 1 } }
    compound = sound_compound.merge(minimumShouldMatch: 0, must: [{ compound: { should: [word], minimumShouldMatch: 1 } }])
    assert_equal [*text_stages(compound), ONLY_IDS], pipeline_of(Event, 'Sound', most_words: true)

    assert_equal [*text_stages({ should: [phrase('& --'), starts('& --')], filter: [], minimumShouldMatch: 1 }), ONLY_IDS],
                 pipeline_of(Event, '& --', most_words: true)
  end

  # ── The scope's conditions ──

  test 'values and ranges are filtered by Atlas, and nulls and other operators matched after' do
    id = BSON::ObjectId.new
    scope = Event.unscoped.and(:secret => false, :deleted_at => nil, :organisation_id.in => [id]).and(:start_time.gte => FROM, :start_time.lt => TO)
    compound = sound_compound(equals('secret', false), { range: { path: 'start_time', gte: FROM, lt: TO } })
    assert_equal [*text_stages(compound), { '$match': { 'deleted_at' => nil, 'organisation_id' => { '$in' => [id] } } }, ONLY_IDS],
                 pipeline_of(Event, 'Sound', scope)
  end

  test 'a range that ends before it starts, which Atlas refuses, is matched after' do
    scope = Event.unscoped.and(:start_time.gte => TO, :start_time.lt => FROM)
    assert_equal [*text_stages(sound_compound), { '$match': { 'start_time' => { '$gte' => TO, '$lt' => FROM } } }, ONLY_IDS],
                 pipeline_of(Event, 'Sound', scope)
  end

  # An $or, and an $and holding another $or with branches of an $and and of two fields
  def scope_with_or_and_and(id)
    Event.unscoped.and('$or' => [{ organisation_id: id }, { secret: false }])
         .and('$or' => [{ '$and' => [{ evergreen: true }, { locked: false }] }, { :browsable => true, :start_time.gte => FROM }])
  end

  test '$or and $and are filtered by Atlas, a vector weight of zero included' do
    id = BSON::ObjectId.new
    compound = sound_compound(
      { compound: { should: [equals('organisation_id', id), equals('secret', false)], minimumShouldMatch: 1 } },
      { compound: { filter: [
        { compound: { should: [
          { compound: { filter: [equals('evergreen', true), equals('locked', false)] } },
          { compound: { filter: [equals('browsable', true), { range: { path: 'start_time', gte: FROM } }] } }
        ], minimumShouldMatch: 1 } }
      ] } }
    )
    [nil, 0].each do |vector_weight|
      assert_equal [*text_stages(compound), ONLY_IDS], pipeline_of(Event, 'Sound', scope_with_or_and_and(id), vector_weight: vector_weight), vector_weight.inspect
    end
  end

  test 'an $or with a null in a branch is matched after, whole, and the rest still filtered by Atlas' do
    id = BSON::ObjectId.new
    scope = Event.unscoped.and(secret: false).and('$or' => [{ organisation_id: id }, { deleted_at: nil }])
    assert_equal [*text_stages(sound_compound(equals('secret', false))), { '$match': { '$or' => [{ 'organisation_id' => id }, { 'deleted_at' => nil }] } }, ONLY_IDS],
                 pipeline_of(Event, 'Sound', scope)
  end

  test 'a child scope narrows the search to the records its children belong to' do
    private_session = create_private_session(practitioner)
    child_scope = PrivateSession.and(id: private_session.id)
    clauses = [phrase('Sound', path: ACCOUNT_FIELDS)]
    assert_equal [*text_stages({ should: clauses, filter: [equals('hidden', false)], minimumShouldMatch: 1 }, index: 'accounts'),
                  { '$match': { '_id' => { '$in' => [private_session.account_id] } } }, ONLY_IDS],
                 pipeline_of(Account, 'Sound', Account.unscoped.and(hidden: false), child_scope: child_scope, autocomplete: nil)
  end

  # ── Vector searches ──

  test 'a vector search with no filters fuses 100 of each kind of result' do
    assert_equal [fusion_stage(sound_compound), ONLY_IDS], vector_pipeline_of(Event, 'Sound', vector_weight: 0.5)
  end

  test 'a vector search with one filter gives it to both searches, and fuses twice the limit of each' do
    scope = Event.unscoped.and(secret: false, deleted_at: nil)
    assert_equal [fusion_stage(sound_compound(equals('secret', false)), filter: { 'secret' => false }, limit: 20, weights: { vectorPipeline: 0.75, textPipeline: 0.25 }),
                  { '$match': { 'deleted_at' => nil } }, { '$limit': 10 }, { '$unset' => ['voyage_embedding'] }],
                 vector_pipeline_of(Event, 'Sound', scope, vector_weight: 0.75, limit: 10, build_records: true)
  end

  test 'a vector search with several filters joins them with $and' do
    scope = Event.unscoped.and(secret: false, locked: false).and(:start_time.gte => FROM, :start_time.lt => TO)
    compound = sound_compound(equals('secret', false), equals('locked', false), { range: { path: 'start_time', gte: FROM, lt: TO } })
    filter = { '$and' => [{ 'secret' => false }, { 'locked' => false }, { 'start_time' => { '$gte' => FROM, '$lt' => TO } }] }
    assert_equal [fusion_stage(compound, filter: filter), ONLY_IDS], vector_pipeline_of(Event, 'Sound', scope, vector_weight: 0.5)
  end

  test 'a vector search matches $or and $and after, though Atlas could filter them' do
    scope = scope_with_or_and_and(BSON::ObjectId.new).and(secret: false)
    match = scope.selector.slice('$or', '$and')
    assert_equal 2, match.length
    assert_equal [fusion_stage(sound_compound(equals('secret', false)), filter: { 'secret' => false }), { '$match': match }, ONLY_IDS],
                 vector_pipeline_of(Event, 'Sound', scope, vector_weight: 0.5)
  end

  test "a vector search with no embedding, or of a model with none, is by text, still matching $or after" do
    selector = { '$or' => [{ 'secret' => false }, { 'locked' => false }] }
    assert_equal [*text_stages(sound_compound), { '$match': selector }, ONLY_IDS],
                 pipeline_of(Event, 'Sound', Event.unscoped.and(selector), vector_weight: 0.5, embedding: nil)

    selector = { '$or' => [{ 'hidden' => false }, { 'has_signed_in' => true }] }
    assert_equal [*text_stages({ should: [phrase('Sound', path: ACCOUNT_FIELDS)], filter: [], minimumShouldMatch: 1 }, index: 'accounts'), { '$match': selector }, ONLY_IDS],
                 pipeline_of(Account, 'Sound', Account.unscoped.and(selector), vector_weight: 0.5, query_vector: VECTOR, autocomplete: nil)
  end

  test "a query vector is used instead of the query's embedding, but not without a vector weight" do
    unasked = ->(*, **) { flunk 'asked for an embedding' }
    assert_equal [fusion_stage(sound_compound, vector: [0.9]), ONLY_IDS],
                 vector_pipeline_of(Event, 'Sound', vector_weight: 0.5, query_vector: [0.9], embedding: unasked)
    [nil, 0].each do |vector_weight|
      assert_equal [*text_stages(sound_compound), ONLY_IDS],
                   pipeline_of(Event, 'Sound', vector_weight: vector_weight, query_vector: [0.9], embedding: unasked)
    end
  end

  test 'the embedding is of the query without the spaces around it' do
    asked = []
    vector_pipeline_of(Event, ' Sound ', vector_weight: 0.5, embedding: lambda { |query, **|
      asked << query
      VECTOR
    })
    assert_equal ['Sound'], asked
  end

  # ── Running them ──

  test 'a vector search that times out is run again as a text search, with the same conditions and no time limit' do
    scope = Event.unscoped.and(secret: false).and('$or' => [{ locked: false }, { evergreen: true }])
    match = { '$match': { '$or' => [{ 'locked' => false }, { 'evergreen' => true }] } }
    compound = sound_compound(equals('secret', false))
    id = BSON::ObjectId.new

    [[50, 'MaxTimeMSExpired'], [65_160, 'Location65160']].each do |code, code_name|
      failing = CapturingCollection.new(error: operation_failure(code: code, code_name: code_name), documents: [{ _id: id }])
      metadata = {}
      collection, results = atlas_search(Event, 'Sound', scope, collection: failing, vector_weight: 0.5, limit: 10, pipeline_metadata: metadata)

      assert_equal [[fusion_stage(compound, filter: { 'secret' => false }, limit: 20), match, { '$limit': 10 }, ONLY_IDS],
                    [*text_stages(compound), match, { '$limit': 10 }, ONLY_IDS]], collection.pipelines
      assert_equal [{ max_time_ms: 1_000 }, {}], collection.kwargs_list
      assert_equal [{ id: id }], results
      assert_equal({ pipeline: 'text_fallback' }, metadata)
    end
  end

  test "a text search that times out, or a vector search that fails otherwise, isn't run again" do
    [[50, {}], [96, { vector_weight: 0.5 }]].each do |code, options|
      failing = CapturingCollection.new(error: operation_failure(code: code, code_name: 'Failed'))
      error = assert_raises(Mongo::Error::OperationFailure) { atlas_search(Event, 'Sound', collection: failing, **options) }
      assert_equal code, error.code
      assert_equal 1, failing.pipelines.length
    end
  end

  # A Sentry span, keeping the data set on it
  class RecordingSpan
    attr_reader :data

    def initialize
      @data = {}
    end

    def set_data(key, value)
      @data[key] = value
    end
  end

  test 'a search says on its Sentry span, and to its caller, which pipeline it used' do
    documents = [{ _id: BSON::ObjectId.new }, { _id: BSON::ObjectId.new }]
    [[{ vector_weight: 0.5, limit: 10, fuzzy_text: true }, 'vector', { 'search.limit' => 10, 'search.fuzzy_text' => true }],
     [{ build_records: true }, 'text', { 'search.build_records' => true }]].each do |options, pipeline, data|
      span = RecordingSpan.new
      metadata = {}
      Sentry.stub(:with_child_span, ->(op:, description:, &block) { block.call(span) if [op, description] == ['search.query', 'Atlas Search'] }) do
        atlas_search(Event, 'Sound', collection: CapturingCollection.new(documents: documents), pipeline_metadata: metadata, **options)
      end
      assert_equal({ 'search.model' => 'Event', 'search.build_records' => false, 'search.fuzzy_text' => false,
                     'search.pipeline' => pipeline, 'search.result_count' => 2 }.merge(data), span.data)
      assert_equal({ pipeline: pipeline }, metadata)
    end
  end

  test 'built records are of the fields the model has, and saved' do
    account = FactoryBot.create(:account, name: 'Sound Person')
    document = Account.collection.find(_id: account.id).first.merge('score' => 1.5)
    _, results = atlas_search(Account, 'Sound', collection: CapturingCollection.new(documents: [document]), build_records: true)

    assert_equal [account], results
    assert_equal 'Sound Person', results.first.name
    assert results.first.persisted?
    refute results.first.attributes.key?('score')
  end
end
