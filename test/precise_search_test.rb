require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")

# /search's precise search options link, which for someone signed in splits the words among the listing's search
# fields (SearchQuerySplitter), with OpenRouter faked and the splitter's Redis cache kept in memory for each test
class PreciseSearchTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods

  # OpenRouter's chat, faked: answers with answer (or raises it), and records each prompt and its options
  def stub_chat(answer, &)
    calls = []
    chat = lambda do |prompt, **options|
      calls << { prompt: prompt, options: options }
      raise answer if answer.is_a?(Class) && answer < Exception

      answer
    end
    SearchQuerySplitter.stub(:cache, ActiveSupport::Cache::MemoryStore.new) do
      OpenRouter.stub(:chat, chat, &)
    end
    calls
  end

  def yoga_in_devon
    { 'q' => 'yoga', 'near' => 'devon', 'from' => nil, 'to' => nil, 'online' => false, 'in_person' => false }
  end

  test "someone signed in has the words of their search split among the events listing's fields" do
    covers_route 'POST /search/precise'
    sign_in(FactoryBot.create(:account))
    calls = stub_chat(yoga_in_devon) do
      visit '/search?q=yoga+in+devon&type=events'
      click_link 'See precise search options'
      assert page.has_field?('near', with: 'devon')
      within('#events-search-form') { assert page.has_field?('q', with: 'yoga') }
    end
    assert_equal 1, calls.length
    assert_includes calls[0][:prompt], 'Search: yoga in devon'
    assert_match(/Today is \w+day \d{4}-\d\d-\d\d/, calls[0][:prompt])
    assert_equal %w[q near from to online in_person], calls[0][:options][:schema][:required]
  end

  test 'someone signed out has all the words of their search in the listing, and no AI is asked' do
    calls = stub_chat(yoga_in_devon) do
      visit '/search?q=yoga+in+devon&type=events'
      assert page.has_link?('See precise search options', href: '/events?search=1&q=yoga%20in%20devon')
    end
    assert_empty calls
  end

  test "organisations and gatherings have only words to search for, so their link isn't split" do
    sign_in(FactoryBot.create(:account))
    %w[organisations gatherings].each do |type|
      visit "/search?q=yoga+in+devon&type=#{type}"
      assert page.has_selector?('.nav-tabs .nav-link.active')
      assert page.has_link?('See precise search options', href: "/#{type}?q=yoga%20in%20devon"), type
    end
  end

  test 'the split takes dates in order and online or in person, not both' do
    covers_route 'POST /search/precise'
    sign_in_with_rack(FactoryBot.create(:account))
    answer = { 'q' => 'breathwork', 'near' => nil, 'from' => '2027-01-09', 'to' => '2027-01-10', 'online' => true, 'in_person' => false }
    stub_chat(answer) { post '/search/precise', type: 'events', q: 'online breathwork 9-10 jan' }
    assert_equal 302, last_response.status
    assert_equal '/events?search=1&q=breathwork&from=2027-01-09&to=2027-01-10&online=1', URI(last_response.location).request_uri

    answer = { 'q' => 'breathwork', 'near' => ' ', 'from' => '2027-01-10', 'to' => '2027-01-09', 'online' => true, 'in_person' => true }
    stub_chat(answer) { post '/search/precise', type: 'events', q: 'breathwork' }
    assert_equal '/events?search=1&q=breathwork&from=2027-01-10', URI(last_response.location).request_uri

    answer = { 'q' => '', 'near' => 'Lisbon', 'from' => 'next week', 'to' => nil, 'online' => false, 'in_person' => true }
    stub_chat(answer) { post '/search/precise', type: 'events', q: 'in person in Lisbon' }
    assert_equal '/events?search=1&near=Lisbon&in_person=1', URI(last_response.location).request_uri
  end

  test 'private sessions are split among their own fields, which have no dates' do
    covers_route 'POST /search/precise'
    sign_in_with_rack(FactoryBot.create(:account))
    answer = { 'q' => 'massage', 'near' => 'Bristol', 'from' => '2027-01-09', 'to' => nil, 'online' => false, 'in_person' => false }
    calls = stub_chat(answer) { post '/search/precise', type: 'private_sessions', q: 'massage in Bristol in january' }
    assert_equal '/private_sessions?q=massage&near=Bristol', URI(last_response.location).request_uri
    assert_equal %w[q near online in_person], calls[0][:options][:schema][:required]
    assert_not_includes calls[0][:prompt], 'from and to'
  end

  test "words that can't be split are all searched for, as when the AI fails or times out" do
    covers_route 'POST /search/precise'
    sign_in_with_rack(FactoryBot.create(:account))
    [Faraday::TimeoutError, JSON::ParserError, TypeError, nil, { 'near' => 'devon' }].each do |answer|
      calls = stub_chat(answer) { post '/search/precise', type: 'events', q: 'yoga in devon' }
      assert_equal 1, calls.length
      assert_equal '/events?search=1&q=yoga%20in%20devon', URI(last_response.location).request_uri, answer.inspect
    end
  end

  test 'a search split once is split from the cache after, until the next day' do
    covers_route 'POST /search/precise'
    sign_in_with_rack(FactoryBot.create(:account))
    calls = stub_chat(yoga_in_devon) do
      post '/search/precise', type: 'events', q: 'yoga in devon'
      post '/search/precise', type: 'events', q: ' Yoga in Devon '
      assert_equal '/events?search=1&q=yoga&near=devon', URI(last_response.location).request_uri
      travel_to(1.day.from_now) { post '/search/precise', type: 'events', q: 'yoga in devon' }
    end
    assert_equal 2, calls.length
  end

  test 'each account has a few searches split an hour, and then has all the words searched for' do
    covers_route 'POST /search/precise'
    limit = AccountLimit::LIMITS[:precise_search][:limit]
    sign_in_with_rack(FactoryBot.create(:account))
    calls = stub_chat(yoga_in_devon) do
      limit.times { |i| post '/search/precise', type: 'events', q: "yoga in devon #{i}" }
      post '/search/precise', type: 'events', q: 'yoga in devon'
      assert_equal '/events?search=1&q=yoga%20in%20devon', URI(last_response.location).request_uri

      # Another account isn't held back by the first's
      sign_in_with_rack(FactoryBot.create(:account))
      post '/search/precise', type: 'events', q: 'yoga in devon'
      assert_equal '/events?search=1&q=yoga&near=devon', URI(last_response.location).request_uri
    end
    assert_equal limit + 1, calls.length
  end

  test "the split needs someone signed in, a listing with fields and some words, or the AI isn't asked" do
    covers_route 'POST /search/precise'
    calls = stub_chat(yoga_in_devon) do
      post '/search/precise', type: 'events', q: 'yoga in devon'
      assert_equal 302, last_response.status
      assert_includes last_response.location, '/accounts/new'

      sign_in_with_rack(FactoryBot.create(:account))
      [{ type: 'organisations', q: 'yoga' }, { type: 'accounts', q: 'yoga' }, { type: 'events', q: ' ' }, { type: 'events' },
       { type: 'events', q: ['yoga'] }, { type: 'events', q: 'a' * 201 }].each do |params|
        post '/search/precise', params
        assert_equal 400, last_response.status, params.inspect
      end

      post '/search/precise', type: 'events', q: 'yoga in devon'
      assert_equal '/events?search=1&q=yoga&near=devon', URI(last_response.location).request_uri
    end
    assert_equal 1, calls.length
  end

  test 'the link opened in a new tab searches the listing for all the words, without asking the AI' do
    covers_route 'GET /search/precise'
    calls = stub_chat(yoga_in_devon) do
      get '/search/precise', type: 'events', q: 'yoga in devon'
      assert_equal '/events?search=1&q=yoga%20in%20devon', URI(last_response.location).request_uri
      get '/search/precise', type: 'private_sessions', q: 'massage'
      assert_equal '/private_sessions?q=massage', URI(last_response.location).request_uri
      get '/search/precise', type: 'organisations', q: 'yoga'
      assert_equal 400, last_response.status
    end
    assert_empty calls
  end
end
