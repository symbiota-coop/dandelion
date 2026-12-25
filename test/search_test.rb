require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")
require_relative 'helpers/atlas_search_helpers'
require_relative 'helpers/private_sessions_helpers'

class SearchTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include AtlasSearchHelpers
  include PrivateSessionsHelpers

  def ajax_search(term = nil, type = nil)
    params = {}
    params[:term] = term if term
    params[:type] = type if type

    header 'X-Requested-With', 'XMLHttpRequest'
    get '/search', params
    last_response.body
  end

  def assert_ajax_includes(term, type, value)
    json_response = JSON.parse(ajax_search(term, type))
    assert_kind_of Array, json_response
    assert(json_response.any? { |r| r['value'].include?(value) })
  end

  def search_filter_for(pipeline)
    pipeline.first.fetch(:$search).fetch(:compound).fetch(:filter)
  end

  def suffix_match_for(pipeline)
    pipeline.find { |stage| stage.key?(:$match) }.fetch(:$match)
  end

  def equals_filters(node)
    case node
    when Array
      node.flat_map { |item| equals_filters(item) }
    when Hash
      if node[:equals]
        [[node[:equals][:path], node[:equals][:value]]]
      elsif node[:compound]
        equals_filters(node[:compound][:filter]) + equals_filters(node[:compound][:should])
      else
        []
      end
    else
      []
    end
  end

  def range_filters(node)
    case node
    when Array
      node.flat_map { |item| range_filters(item) }
    when Hash
      if node[:range]
        node[:range].except(:path).map { |operator, value| [node[:range][:path], operator, value] }
      elsif node[:compound]
        range_filters(node[:compound][:filter]) + range_filters(node[:compound][:should])
      else
        []
      end
    else
      []
    end
  end

  def stringify_keys(hash)
    hash.transform_keys(&:to_s)
  end

  def search_with_vector_stub(collection, query: 'Sound')
    OpenRouter.stub(:embedding, [0.1, 0.2, 0.3]) do
      Event.stub(:collection, collection) do
        Event.search(query, Event.unscoped, regex_search: false, vector_weight: 0.5)
      end
    end
  end

  test 'full page search for events' do
    covers_route 'GET /search'
    create_event(name: 'Full Page Event Search', prices: [0])

    visit '/search?q=Full&type=events'
    assert page.has_selector?('.nav-tabs .nav-link.active', text: 'Events')
    assert page.has_content?('Full Page Event Search')
  end

  test "the events found have their images' urls looked up together, and not at all once their blocks are cached" do
    image_uid = Dragonfly.app.store(File.binread('app/assets/images/test-event.jpg'))
    %i[event1 event2 event3].each do |name|
      create_event(as: name, name: "Sound #{name}")
      instance_variable_get(:"@#{name}").set(has_image: true, image_uid: image_uid, image_width_unmagic: 1920, image_height_unmagic: 1080)
    end
    image_lookups = lambda do
      commands = mongo_commands_during do
        visit '/search?q=Sound&type=events'
        assert page.has_selector?('#events .block-image img', count: 3)
      end
      commands.count { |command| command['find'] == 'dragonfly_jobs' }
    end
    # Makes the images and their jobs
    image_lookups.call
    assert_equal 2, DragonflyJob.count
    assert_equal 0, image_lookups.call
    Fragment.delete_all
    assert_equal 1, image_lookups.call
  end

  test 'full page search for accounts' do
    FactoryBot.create(:account, name: 'Full Page Account Search', has_signed_in: true)

    visit '/search?q=Full&type=accounts'
    assert page.has_selector?('.nav-tabs .nav-link.active', text: 'People')
    assert page.has_content?('Full Page Account Search')
  end

  test 'full page search for organisations' do
    create_organisation(name: 'Full Page Organisation Search')

    visit '/search?q=Full&type=organisations'
    assert page.has_selector?('.nav-tabs .nav-link.active', text: 'Organisations')
    assert page.has_content?('Full Page Organisation Search')
  end

  test 'full page search for gatherings' do
    create_gathering(:public, name: 'Full Page Gathering Search')

    visit '/search?q=Full&type=gatherings'
    assert page.has_selector?('.nav-tabs .nav-link.active', text: 'Gatherings')
    assert page.has_content?('Full Page Gathering Search')
  end

  test "each tab of the search links to its own listing's search for the same words" do
    {
      'events' => '/events?search=1&q=yoga%20%26%20tea',
      'organisations' => '/organisations?q=yoga%20%26%20tea',
      'gatherings' => '/gatherings?q=yoga%20%26%20tea',
      'private_sessions' => '/private_sessions?q=yoga%20%26%20tea'
    }.each do |type, href|
      visit "/search?q=yoga+%26+tea&type=#{type}"
      assert page.has_selector?('.nav-tabs .nav-link.active')
      assert page.has_link?('See precise search options', href: href), type
    end
  end

  test 'people have no listing, so their tab has no precise search link' do
    visit '/search?q=yoga&type=accounts'
    assert page.has_selector?('.nav-tabs .nav-link.active', text: 'People')
    assert page.has_no_link?('See precise search options')
  end

  test 'the private sessions tab finds listed private sessions by their title, description or tags' do
    sky = practitioner
    create_private_session(sky, title: 'Breathwork for grief')
    create_private_session(sky, title: 'Somatic coaching', description: 'Gentle breathwork and movement')
    create_private_session(sky, title: 'Breathwork in secret', secret: true)
    create_private_session(sky, title: 'Deep tissue massage')

    visit '/search'
    fill_in 'q', with: 'breathwork'
    find('#search-form input[name="q"]').send_keys(:enter)
    assert page.has_selector?('.nav-tabs .nav-link.active', text: 'Events')
    within('.nav-tabs') { click_on 'Private sessions' }
    assert page.has_selector?('.nav-tabs .nav-link.active', text: 'Private sessions')
    assert page.has_link?('Breathwork for grief')
    assert page.has_link?('Somatic coaching')
    assert page.has_no_link?('Breathwork in secret')
    assert page.has_no_link?('Deep tissue massage')
  end

  test 'the private sessions tab finds private sessions by the name of whoever gives them, as it changes' do
    sky = practitioner
    create_private_session(sky, title: 'Deep tissue massage')
    create_private_session(FactoryBot.create(:account, name: 'Rowan Gardener'), title: 'Somatic coaching')

    visit '/search?q=Practitioner&type=private_sessions'
    assert page.has_link?('Deep tissue massage')
    assert page.has_no_link?('Somatic coaching')

    sky.update!(name: 'Sky Wanderer')
    visit '/search?q=Wanderer&type=private_sessions'
    assert page.has_link?('Deep tissue massage')
    visit '/search?q=Practitioner&type=private_sessions'
    assert page.has_selector?('.nav-tabs .nav-link.active', text: 'Private sessions')
    assert page.has_no_link?('Deep tissue massage')
  end

  test 'the quick search suggests listed private sessions by title' do
    create_private_session(practitioner, title: 'Breathwork for grief')
    create_private_session(practitioner(email: 'other@example.com'), title: 'Breathwork in secret', secret: true)

    assert_ajax_includes('Breathwork', 'private_sessions', 'private_session:"Breathwork for grief"')
    assert_not_includes JSON.parse(ajax_search('Breathwork', 'private_sessions')).pluck('label'), 'Breathwork in secret'
  end

  test 'search with private session prefix redirects to the private session when exact match' do
    private_session = create_private_session(practitioner, title: 'Exact Match Session')

    visit '/search?q=private_session:"Exact Match Session"'
    assert page.has_current_path?("/ps/#{private_session.slug}", ignore_query: true)
  end

  test 'search with private session prefix redirects by the whole title, not by what is left once online is taken out of it' do
    online_coaching = create_private_session(practitioner, title: 'Online Coaching', delivery: 'online')
    coaching = create_private_session(practitioner(email: 'other@example.com'), title: 'Coaching', delivery: 'either')

    visit '/search?q=private_session%3A%22Online%20Coaching%22'
    assert page.has_current_path?("/ps/#{online_coaching.slug}", ignore_query: true)

    # With none of that title, the results show rather than the one titled with the words left
    online_coaching.destroy
    visit '/search?q=private_session%3A%22Online%20Coaching%22'
    assert page.has_selector?('.nav-tabs .nav-link.active', text: 'Private sessions')
    assert page.has_current_path?('/search', ignore_query: true)
    assert page.has_link?('Coaching', href: /#{coaching.slug}/)
  end

  test 'search with event prefix redirects by the whole name, not by what is left once online is taken out of it' do
    create_event(as: :online_breathwork, name: 'Online Breathwork', location: 'Online', prices: [0])
    create_event(as: :breathwork, name: 'Breathwork', location: 'Online', prices: [0])

    visit '/search?q=event%3A%22Online%20Breathwork%22'
    assert page.has_current_path?("/e/#{@online_breathwork.slug}", ignore_query: true)
  end

  test 'search with event prefix redirects to event page when exact match' do
    create_event(name: 'Exact Match Event', prices: [0])

    visit '/search?q=event:"Exact Match Event"'
    assert page.has_current_path?("/e/#{@event.slug}", ignore_query: true)
  end

  test 'search with account prefix redirects to account page when exact match' do
    account = FactoryBot.create(:account, name: 'Exact Match Account', has_signed_in: true)

    visit '/search?q=account:"Exact Match Account"'
    assert page.has_current_path?("/u/#{account.username}", ignore_query: true)
  end

  test 'search with organisation prefix redirects to organisation page when exact match' do
    create_organisation(name: 'Exact Match Organisation')

    visit '/search?q=organisation:"Exact Match Organisation"'
    assert page.has_current_path?("/o/#{@organisation.slug}", ignore_query: true)
  end

  test 'search with gathering prefix redirects to gathering page when exact match' do
    create_gathering(:public, name: 'Exact Match Gathering')

    visit '/search?q=gathering:"Exact Match Gathering"'
    assert page.has_current_path?("/g/#{@gathering.slug}", ignore_query: true)
  end

  test 'search parses query with prefix without quotes' do
    create_event(name: 'Unquoted Event Search', prices: [0])

    visit '/search?q=event:Unquoted'
    # Should stay on search page (partial match doesn't redirect)
    assert page.has_current_path?('/search', ignore_query: true)
    assert page.has_selector?('.nav-tabs .nav-link.active', text: 'Events')
    assert page.has_content?('Unquoted Event Search')
  end

  # ═══════════════════════════════════════════════════════════════════════════
  # Ajax search
  # ═══════════════════════════════════════════════════════════════════════════

  test 'ajax search returns json for events' do
    create_event(name: 'Test Event Search', prices: [0])
    assert_ajax_includes('Test', 'events', 'Test Event Search')
  end

  test 'ajax search returns json for organisations' do
    create_organisation(name: 'Test Organisation Search')
    assert_ajax_includes('Test', 'organisations', 'Test Organisation Search')
  end

  test 'ajax search returns json for gatherings' do
    create_gathering(:public, name: 'Test Gathering Search')
    assert_ajax_includes('Test', 'gatherings', 'Test Gathering Search')
  end

  test 'ajax search returns all types when no type specified' do
    FactoryBot.create(:account, name: 'Test Account', has_signed_in: true)
    create_organisation(name: 'Test Organisation')
    create_gathering(:public, name: 'Test Gathering')
    create_event(name: 'Test Event', prices: [0])

    json_response = JSON.parse(ajax_search('Test'))
    assert_kind_of Array, json_response
    assert(json_response.any? { |r| r['value'].include?('Test Event') })
    assert(json_response.any? { |r| r['value'].include?('Test Account') })
    assert(json_response.any? { |r| r['value'].include?('Test Organisation') })
    assert(json_response.any? { |r| r['value'].include?('Test Gathering') })
  end

  test 'the quick search finds what has both words of two, in any order, and not what has only one' do
    create_event(name: 'Circle of Trees', prices: [0])
    create_organisation(name: 'Circle of Song')

    labels = JSON.parse(ajax_search('trees circle')).pluck('label')
    assert(labels.any? { |label| label.start_with?('Circle of Trees') }, labels.inspect)
    assert_not_includes labels, 'Circle of Song'
  end

  test 'the quick search splits words at punctuation, as Atlas does' do
    create_event(name: 'Circle of Trees', prices: [0])
    create_organisation(name: 'Circle of Song')

    ['circle, trees', 'circle,trees'].each do |query|
      labels = JSON.parse(ajax_search(query)).pluck('label')
      assert(labels.any? { |label| label.start_with?('Circle of Trees') }, "#{query}: #{labels.inspect}")
      assert_not_includes labels, 'Circle of Song', query
    end
  end

  test 'the quick search matches words at the start of a word, not inside one' do
    create_organisation(name: 'Sound Bath Collective')
    create_organisation(name: 'Sound Sabbath')

    labels = JSON.parse(ajax_search('sound bath')).pluck('label')
    assert_includes labels, 'Sound Bath Collective'
    assert_not_includes labels, 'Sound Sabbath'
  end

  # The names of the events a search for most words finds, in the test database
  def event_names_found(query)
    Event.search(query, Event.all, most_words: true).pluck(:name).sort
  end

  test 'a search for most words finds words with an apostrophe, whichever apostrophe the query and the record have' do
    ["An evening with O'Neil", 'An evening with O’NEIL', 'An evening with OʼNeil', "O'Brien in concert", 'Rock’n’roll night'].each { |name| create_event(name: name, prices: [0]) }
    oneils = ["An evening with O'Neil", 'An evening with O’NEIL', 'An evening with OʼNeil'].sort

    Searchable::APOSTROPHES.each do |apostrophe|
      assert_equal oneils, event_names_found("o#{apostrophe}neil"), apostrophe
      assert_equal ['Rock’n’roll night'], event_names_found("rock#{apostrophe}n#{apostrophe}roll"), apostrophe
    end
    assert_empty event_names_found("O'Neil's")
  end

  test 'a search for most words finds accented words, and plain words in accented text' do
    create_event(name: 'Café Bath', prices: [0])
    create_event(name: 'Decafé Sabbath', prices: [0])

    assert_equal ['Café Bath'], event_names_found('CAFÉ')
    assert_equal ['Café Bath'], event_names_found('bath')
  end

  test 'a search for most words matches words with an apostrophe or an accent only at the start of a word' do
    ["Meet O'Neil", "Meet Mr.O'Neil", "Meet damp_o'neil_8", "Meet McO'Neil", "Meet ÉO'Neil", "Meet É.O'Neil"].each { |name| create_event(name: name, prices: [0]) }
    ['Été bath', 'Été Sabbath', 'Été damp_bath_8', 'Été Mr.Bath'].each { |name| create_event(name: name, prices: [0]) }

    assert_equal ["Meet O'Neil"], event_names_found('O’Neil')
    assert_equal ['Été bath'], event_names_found('bath')
  end

  test "the start of a word means the same to MongoDB as to Ruby, so the database's candidates are those Ruby counts" do
    names = ["O'Neil", 'Mr O’NEIL', "Mr.O'Neil", "damp_o'neil", "McO'Neil", "ÉO'Neil", "É.O'Neil", "ß.O'Neil", "e\u0301O'Neil", '٣.OʼNeil', "É. O'Neil"]
    names.each { |name| create_event(name: name, prices: [0]) }

    regex = Event.word_start_regex("O'Neil")
    starting = ["O'Neil", 'Mr O’NEIL', "É. O'Neil"].sort
    assert_equal starting, names.grep(regex).sort
    assert_equal starting, Event.and(name: regex).pluck(:name).sort
  end

  test 'the quick search finds what has all but one word of three, and not what has only one' do
    create_organisation(name: 'Oxford Psychedelic Society')
    create_organisation(name: 'Society for Humanity')

    labels = JSON.parse(ajax_search('psychedelic society london')).pluck('label')
    assert_includes labels, 'Oxford Psychedelic Society'
    assert_not_includes labels, 'Society for Humanity'
  end

  test "the quick search doesn't count a 3-letter word like the when the query has longer ones" do
    create_organisation(name: 'Circle of Trees Collective')
    create_organisation(name: 'The Lotus Circle')

    labels = JSON.parse(ajax_search('circle of the trees')).pluck('label')
    assert_includes labels, 'Circle of Trees Collective'
    assert_not_includes labels, 'The Lotus Circle'
  end

  test 'ajax search rejects queries shorter than 3 characters' do
    assert_empty ajax_search('ab')
    # Verify boundary: 3 characters should work
    FactoryBot.create(:account, name: 'ABC Test User', has_signed_in: true)
    assert_ajax_includes('ABC', 'accounts', 'ABC Test User')
  end

  test 'ajax search rejects queries longer than 200 characters' do
    assert_empty ajax_search('a' * 201)
    # Verify boundary: 200 characters should work
    FactoryBot.create(:account, name: 'Boundary Test Account', has_signed_in: true)
    json_response = JSON.parse(ajax_search('Boundary' + ('x' * 192), 'accounts'))
    assert_kind_of Array, json_response
  end

  test 'ajax search returns plain text labels without html' do
    xss_name = '<img src=x onerror=alert(1)> XSS Account'
    account = FactoryBot.create(:account, name: 'XSS Account', has_signed_in: true)
    account.set(name: xss_name)

    result = JSON.parse(ajax_search('XSS', 'accounts')).find { |r| r['value'].include?('XSS Account') }
    assert result
    assert_equal xss_name, result['label']
    assert_equal 'bi-person-fill', result['icon']
  end

  # ═══════════════════════════════════════════════════════════════════════════
  # Atlas search filter translation
  # ═══════════════════════════════════════════════════════════════════════════

  test 'pushes supported organisation event filters into atlas search' do
    collection = CapturingCollection.new
    organisation_id = BSON::ObjectId.new
    from = Time.utc(2026, 7, 4, 23)
    scope = Event.unscoped
                 .and('$or' => [{ organisation_id: organisation_id }, { cohosts_ids_cache: organisation_id }])
                 .and(deleted_at: nil)
                 .and(secret: false)
                 .future_current_evergreen(from)

    Event.stub(:collection, collection) do
      Event.search('Sound', scope, regex_search: false)
    end

    filter = search_filter_for(collection.pipelines.first)
    suffix_match = suffix_match_for(collection.pipelines.first)

    assert_includes equals_filters(filter), ['organisation_id', organisation_id]
    assert_includes equals_filters(filter), ['cohosts_ids_cache', organisation_id]
    assert_includes equals_filters(filter), ['secret', false]
    assert_includes range_filters(filter), ['start_time', :gte, from]
    assert_includes range_filters(filter), ['end_time', :gte, from]
    assert_includes equals_filters(filter), ['show_after_start_time', true]
    assert_includes equals_filters(filter), ['evergreen', true]

    refute_includes suffix_match.keys.map(&:to_s), '$or'
    assert_equal({ 'deleted_at' => nil }, stringify_keys(suffix_match))
  end

  test 'leaves unsupported or branch in post search match' do
    collection = CapturingCollection.new
    organisation_id = BSON::ObjectId.new
    scope = Event.unscoped.and('$or' => [{ organisation_id: organisation_id }, { deleted_at: nil }])

    Event.stub(:collection, collection) do
      Event.search('Sound', scope, regex_search: false)
    end

    filter = search_filter_for(collection.pipelines.first)
    suffix_match = suffix_match_for(collection.pipelines.first)

    refute_includes equals_filters(filter), ['organisation_id', organisation_id]
    assert_includes suffix_match.keys.map(&:to_s), '$or'
  end

  test 'falls back to text search when mongot times out' do
    collection = CapturingCollection.new(
      error: operation_failure(code: 65_160, code_name: 'Location65160', message: 'remote error from mongot: operation exceeded time limit')
    )

    results = search_with_vector_stub(collection)

    assert_equal 2, collection.pipelines.length
    assert collection.pipelines.first.first.key?(:$rankFusion)
    assert collection.pipelines.last.first.key?(:$search)
    assert_equal 1000, collection.kwargs_list.first[:max_time_ms]
    assert_equal [], results
  end

  test 'falls back to text search when maxTimeMS expires' do
    collection = CapturingCollection.new(
      error: operation_failure(code: 50, code_name: 'MaxTimeMSExpired')
    )

    results = search_with_vector_stub(collection)

    assert_equal 2, collection.pipelines.length
    assert collection.pipelines.first.first.key?(:$rankFusion)
    assert collection.pipelines.last.first.key?(:$search)
    assert_equal [], results
  end

  test 'reraises unexpected atlas search operation failures' do
    collection = CapturingCollection.new(
      error: operation_failure(code: 96, code_name: 'OperationNotSupportedInTransaction')
    )

    error = assert_raises(Mongo::Error::OperationFailure) do
      search_with_vector_stub(collection)
    end

    assert_equal 96, error.code
    assert_equal 1, collection.pipelines.length
  end

  def should_clauses_for(pipeline)
    pipeline.first.fetch(:$search).fetch(:compound).fetch(:should)
  end

  test 'searches of a model with autocomplete fields also match the start of a word in each' do
    collection = CapturingCollection.new
    Account.stub(:collection, collection) { Account.search('Alek', Account.unscoped, regex_search: false) }
    assert_includes should_clauses_for(collection.pipelines.first), { autocomplete: { query: 'Alek', path: 'name' } }
    assert_includes should_clauses_for(collection.pipelines.first), { autocomplete: { query: 'Alek', path: 'username' } }

    collection = CapturingCollection.new
    Account.stub(:collection, collection) { Account.search('Alek', Account.unscoped, regex_search: false, autocomplete: nil) }
    assert(should_clauses_for(collection.pipelines.first).none? { |clause| clause.key?(:autocomplete) })
  end

  test 'a search for most words requires most of its words of 4 letters or more, one letter out from 5 letters, two from 6' do
    collection = CapturingCollection.new
    Event.stub(:collection, collection) { Event.search('the circle of tree dance', Event.unscoped, regex_search: false, fuzzy_text: true, most_words: true) }
    compound = collection.pipelines.first.first.fetch(:$search).fetch(:compound)

    assert_equal 0, compound[:minimumShouldMatch]
    assert_equal [{ compound: { should: [
      { compound: { should: [{ text: { query: 'circle', path: Event.search_fields, fuzzy: { maxEdits: 2, prefixLength: 2 } } },
                             { autocomplete: { query: 'circle', path: 'name' } }], minimumShouldMatch: 1 } },
      { compound: { should: [{ text: { query: 'tree', path: Event.search_fields } },
                             { autocomplete: { query: 'tree', path: 'name' } }], minimumShouldMatch: 1 } },
      { compound: { should: [{ text: { query: 'dance', path: Event.search_fields, fuzzy: { maxEdits: 1, prefixLength: 2 } } },
                             { autocomplete: { query: 'dance', path: 'name' } }], minimumShouldMatch: 1 } }
    ], minimumShouldMatch: 2 } }], compound[:must]

    collection = CapturingCollection.new
    Event.stub(:collection, collection) { Event.search('the circle of tree', Event.unscoped, regex_search: false, fuzzy_text: true) }
    compound = collection.pipelines.first.first.fetch(:$search).fetch(:compound)
    assert_equal 1, compound[:minimumShouldMatch]
    assert_nil compound[:must]
  end

  test 'the words a search for most words counts are those of 4 letters or more, or if there are none, the longest' do
    assert_equal %w[circle Trees], Event.significant_words('the circle of Trees trees')
    assert_equal %w[zen art], Event.significant_words('a zen art')
    assert_equal %w[circle trees], Event.significant_words('circle,trees')
    assert_equal %w[circle trees], Event.significant_words('circle, trees')
    assert_equal ["O'Sullivan's", 'trees'], Event.significant_words("O'Sullivan's 'trees'")
    assert_equal %w[trees], Event.significant_words("ʼtreesʼ")
    assert_equal %w[of], Event.significant_words('a of')
    assert_empty Event.significant_words('& --')
    # Atlas doesn't split a word at an underscore, or a full stop within it
    assert_equal %w[damp_resonance_8], Account.significant_words('damp_resonance_8')
    assert_equal %w[Mr.Smith], Event.significant_words('Mr.Smith')
    assert_equal %w[circle trees], Event.significant_words('circle. trees.')
  end

  test 'a search for most words lets a word be one letter out from 5 letters and two from 6, so steven finds stephen' do
    assert_equal [0, 0, 1, 2, 2], %w[sun tree dance steven michael].map(&Event.method(:fuzzy_edits))

    collection = CapturingCollection.new
    Account.stub(:collection, collection) { Account.search('steven reid', Account.unscoped, regex_search: false, fuzzy_text: true, most_words: true) }
    word_clauses = collection.pipelines.first.first.dig(:$search, :compound, :must, 0, :compound, :should)
    steven = word_clauses.first.dig(:compound, :should).find { |clause| clause.key?(:text) }
    assert_equal({ query: 'steven', path: Account.search_fields - %w[email], fuzzy: { maxEdits: 2, prefixLength: 2 } }, steven[:text])
  end

  test "the quick search's Atlas pipeline searches for a username as the one token Atlas keeps it" do
    collection = CapturingCollection.new
    Account.stub(:collection, collection) do
      Account.search('damp_resonance_8', Account.search_scope, regex_search: false, fuzzy_text: true, most_words: true)
    end
    compound = collection.pipelines.first.first.fetch(:$search).fetch(:compound)

    word_clauses = compound.dig(:must, 0, :compound, :should)
    assert_equal 1, word_clauses.length
    alternatives = word_clauses.first.dig(:compound, :should)
    assert_equal 'damp_resonance_8', alternatives.find { |clause| clause.key?(:text) }.dig(:text, :query)
    assert_includes alternatives, { autocomplete: { query: 'damp_resonance_8', path: 'username' } }
    # Still only among public accounts
    assert_equal [['has_signed_in', true], ['hidden', false]].sort, equals_filters(compound[:filter]).sort
  end

  test 'the quick search finds a public account by its username, and not by a word in the middle of one' do
    FactoryBot.create(:account, name: 'Morgan Taylor', username: 'damp_resonance_8', has_signed_in: true)
    FactoryBot.create(:account, name: 'Hidden Person', username: 'damp_resonance_9', has_signed_in: true, hidden: true)

    labels = JSON.parse(ajax_search('damp_resonance_8', 'accounts')).pluck('label')
    assert_includes labels, 'Morgan Taylor'
    assert_not_includes labels, 'Hidden Person'
    # Atlas wouldn't find resonance in damp_resonance_8, so nor does the regex search
    assert_not_includes JSON.parse(ajax_search('resonance', 'accounts')).pluck('label'), 'Morgan Taylor'
  end

  test 'a search for most words requires two thirds of its words, rounded up' do
    assert_equal [1, 2, 2, 3, 4, 4, 5, 6, 7], [1, 2, 3, 4, 5, 6, 7, 8, 10].map(&Event.method(:required_word_count))
  end

  test "each searchable model's autocomplete fields are among its search fields" do
    AtlasChecks.searchable_models.each do |model|
      model.autocomplete_fields.each { |field| assert_includes model.search_fields, field, model.name }
    end
  end

  test "a given query vector is searched with, rather than the query's embedding" do
    collection = CapturingCollection.new
    vector = [0.4, 0.5, 0.6]

    Event.stub(:collection, collection) do
      OpenRouter.stub(:embedding, ->(*) { flunk 'asked OpenRouter for an embedding' }) do
        Event.search('Sound', Event.unscoped, regex_search: false, vector_weight: 0.5, query_vector: vector)
      end
    end

    vector_search = collection.pipelines.first.first.dig(:$rankFusion, :input, :pipelines, :vectorPipeline, 0, :$vectorSearch)
    assert_equal vector, vector_search[:queryVector]
  end

  test 'the vector search compares every event the filter leaves, with no candidates to pick, which Atlas refuses beside exact' do
    collection = CapturingCollection.new
    search_with_vector_stub(collection)

    vector_search = collection.pipelines.first.first.dig(:$rankFusion, :input, :pipelines, :vectorPipeline, 0, :$vectorSearch)
    assert_equal true, vector_search[:exact]
    refute vector_search.key?(:numCandidates)
    assert_equal [0.1, 0.2, 0.3], vector_search[:queryVector]
  end

  test "words searched for again use the embedding they had, whatever their capitals and spaces, and other words don't" do
    asked = []
    embedding = lambda do |query, **|
      asked << query
      [asked.length.to_f]
    end
    OpenRouter.stub(:embedding, embedding) do
      assert_equal [1.0], Searchable.query_embedding('Sound bath')
      assert_equal [1.0], Searchable.query_embedding(' sound  BATH ')
      assert_equal [2.0], Searchable.query_embedding('sound healing')
    end
    assert_equal ['Sound bath', 'sound healing'], asked
  end

  test "an embedding that fails isn't kept, so the next search asks again" do
    OpenRouter.stub(:embedding, ->(*, **) { raise Faraday::TimeoutError }) { assert_nil Searchable.query_embedding('Sound bath') }
    OpenRouter.stub(:embedding, nil) { assert_nil Searchable.query_embedding('Sound bath') }
    OpenRouter.stub(:embedding, [0.5]) { assert_equal [0.5], Searchable.query_embedding('Sound bath') }
  end

  test "the whole-word check searches for a whole token as Atlas sees it, not part of one like O'Sullivan's Sullivan" do
    older = FactoryBot.create(:account, name: 'Bartholomew Smith', created_at: 1.day.ago)
    FactoryBot.create(:account, name: "Clare O'Sullivan")

    assert_equal [older, 'Bartholomew'], AtlasChecks.send(:sample, Account, 'name')
  end

  test "an email finds nothing for those who can't see emails, not those whose name its first word starts" do
    account = FactoryBot.create(:account, name: 'Tatiana Example', email: 'tatiana@example.nl')
    collection = CapturingCollection.new(documents: [{ _id: account.id }])

    assert_equal [account.id], Account.stub(:collection, collection) { Account.search('Tatiana', Account.all, regex_search: false).pluck(:id) }
    assert_empty Account.stub(:collection, collection) { Account.search('tatiana@example.nl', Account.all, regex_search: false).pluck(:id) }
    assert_equal 1, collection.pipelines.length
    assert_equal [account.id], Account.search('tatiana@example.nl', Account.all, regex_search: false, emails: true).pluck(:id)
  end

  # Atlas Search as far as email goes: a search finds the record only if it searches the email field. Other queries
  # go to the collection
  class EmailMatchingCollection < SimpleDelegator
    def initialize(collection, id)
      super(collection)
      @id = id
    end

    def aggregate(pipeline, **)
      should = pipeline.first.dig(:$search, :compound, :should)
      should.any? { |clause| Array(clause.dig(:phrase, :path)).include?('email') } ? [{ _id: @id }] : []
    end
  end

  test "the Atlas checks check that an account's email, or the part of it from its @, finds it only for email viewers" do
    FactoryBot.create(:account, email: 'older@example.org', created_at: 1.day.ago)
    account = FactoryBot.create(:account, name: 'Robin Recent', email: 'robin.recent@example.com')

    checks = Account.stub(:collection, EmailMatchingCollection.new(Account.collection, account.id)) { AtlasChecks.send(:email_checks, Account, 'Account') }

    refused, viewer = checks
    assert_equal "Email search refused to those who can't see emails", refused.name
    assert_equal true, refused.ok, refused.detail
    assert_equal 'Email search for those who can see emails', viewer.name
    assert_equal true, viewer.ok, viewer.detail
  end

  test 'the Atlas checks page checks each searchable model, and fails them on plain MongoDB' do
    covers_route 'GET /stats/atlas'
    assert_equal %w[Account Activity Event EventFeedback Gathering LocalGroup Organisation Pmail PrivateSession], AtlasChecks.searchable_models.map(&:name)

    sign_in_with_rack(FactoryBot.create(:account, admin: true))
    get '/stats/atlas'

    assert last_response.ok?, last_response.status.to_s
    AtlasChecks.searchable_models.each { |model| assert_includes last_response.body, "<th colspan=\"4\">#{model.name}</th>" }
    assert_includes last_response.body, 'Event embeddings'
    assert_includes last_response.body, 'Quick search by a whole username'
    assert_includes last_response.body, 'Failed'
  end

  test 'built search results count as saved, so their through associations query the database' do
    account = FactoryBot.create(:account)
    followee = FactoryBot.create(:account)
    Follow.create!(follower: account, followee: followee)
    collection = CapturingCollection.new(documents: [Account.collection.find(_id: account.id).first])

    results = Account.stub(:collection, collection) do
      Account.search(account.name, Account.unscoped, build_records: true, regex_search: false)
    end

    result = results.first
    assert result.persisted?
    assert_equal followee, result.network.find(followee.id)
  end
end
