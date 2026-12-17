require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")

# Searches whose words are split among the listing's search fields by AI (SearchQuerySplitter): /search's events, and
# its precise search options link. OpenRouter is faked, and the splitter's Redis cache and the count of splits
# (Rack::Attack's cache) are kept in memory for each test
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
      Rack::Attack.stub(:cache, Rack::Attack::Cache.new(store: ActiveSupport::Cache::MemoryStore.new)) do
        OpenRouter.stub(:chat, chat, &)
      end
    end
    calls
  end

  def yoga_in_devon
    { 'q' => 'yoga', 'near' => 'devon', 'from' => nil, 'to' => nil, 'online' => false, 'in_person' => false }
  end

  test "the words of a search are split among the private sessions listing's fields" do
    covers_route 'POST /search/precise'
    answer = { 'q' => 'massage', 'near' => 'Lisbon', 'online' => false, 'in_person' => false }
    calls = stub_chat(answer) do
      visit '/search?q=massage+in+Lisbon&type=private_sessions'
      click_link 'See precise search options'
      assert page.has_field?('near', with: 'Lisbon')
      assert page.has_field?('private-sessions-search-q', with: 'massage')
    end
    assert_equal 1, calls.length
    assert_includes calls[0][:prompt], 'Search: massage in Lisbon'
    assert_equal %w[q near online in_person], calls[0][:options][:schema][:required]
  end

  test 'the prompt gives the AI today, so it can find dates in the words' do
    calls = stub_chat(yoga_in_devon) { post '/search/precise', type: 'events', q: 'yoga in devon this weekend' }
    assert_match(/Today is \w+day \d{4}-\d\d-\d\d/, calls[0][:prompt])
    assert_equal %w[q near from to online in_person], calls[0][:options][:schema][:required]
  end

  test "organisations and gatherings have only words to search for, so their link isn't split" do
    %w[organisations gatherings].each do |type|
      visit "/search?q=yoga+in+devon&type=#{type}"
      assert page.has_selector?('.nav-tabs .nav-link.active')
      assert page.has_link?('See precise search options', href: "/#{type}?q=yoga%20in%20devon"), type
    end
  end

  test 'the split takes dates in order and online or in person, not both' do
    covers_route 'POST /search/precise'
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
    answer = { 'q' => 'massage', 'near' => 'Bristol', 'from' => '2027-01-09', 'to' => nil, 'online' => false, 'in_person' => false }
    calls = stub_chat(answer) { post '/search/precise', type: 'private_sessions', q: 'massage in Bristol in january' }
    assert_equal '/private_sessions?q=massage&near=Bristol', URI(last_response.location).request_uri
    assert_equal %w[q near online in_person], calls[0][:options][:schema][:required]
    assert_not_includes calls[0][:prompt], 'from and to'
  end

  test "words that can't be split are all searched for, as when the AI fails or times out" do
    covers_route 'POST /search/precise'
    [Faraday::TimeoutError, JSON::ParserError, TypeError, nil, { 'near' => 'devon' }].each do |answer|
      calls = stub_chat(answer) { post '/search/precise', type: 'events', q: 'yoga in devon' }
      assert_equal 1, calls.length
      assert_equal '/events?search=1&q=yoga%20in%20devon', URI(last_response.location).request_uri, answer.inspect
    end
  end

  test 'a search split once is split from the cache after, until the next day' do
    covers_route 'POST /search/precise'
    calls = stub_chat(yoga_in_devon) do
      post '/search/precise', type: 'events', q: 'yoga in devon'
      post '/search/precise', type: 'events', q: ' Yoga in Devon '
      assert_equal '/events?search=1&q=yoga&near=devon', URI(last_response.location).request_uri
      travel_to(1.day.from_now) { post '/search/precise', type: 'events', q: 'yoga in devon' }
    end
    assert_equal 2, calls.length
  end

  test 'searches are split up to a cap an hour, shared by everyone, and the admins are emailed when it is reached' do
    covers_route 'POST /search/precise'
    admin = FactoryBot.create(:account, admin: true)
    limit = SearchQuerySplitter::HOURLY_LIMIT
    emails = nil
    # Counted by the hour, so from the start of one
    travel_to(Time.zone.now.beginning_of_hour + 1.minute)
    calls = stub_chat(yoga_in_devon) do
      emails = recorded_emails do
        (limit - 1).times { |i| post '/search/precise', type: 'events', q: "yoga in devon #{i}" }
        # Signed in or not, it's the same cap
        sign_in_with_rack(FactoryBot.create(:account))
        post '/search/precise', type: 'events', q: 'yoga in devon'
        assert_equal '/events?search=1&q=yoga&near=devon', URI(last_response.location).request_uri

        clear_cookies
        post '/search/precise', type: 'events', q: 'yoga by the sea'
        assert_equal '/events?search=1&q=yoga%20by%20the%20sea', URI(last_response.location).request_uri
        post '/search/precise', type: 'events', q: 'dance by the sea'
        assert_equal '/events?search=1&q=dance%20by%20the%20sea', URI(last_response.location).request_uri
        # What was split before the cap still is
        post '/search/precise', type: 'events', q: 'yoga in devon'
        assert_equal '/events?search=1&q=yoga&near=devon', URI(last_response.location).request_uri

        travel 1.hour
        post '/search/precise', type: 'events', q: 'dance by the sea'
        assert_equal '/events?search=1&q=yoga&near=devon', URI(last_response.location).request_uri
      end
    end
    assert_equal limit + 1, calls.length
    # Once, as the cap is first reached (signing in emails the account that signs in)
    alerts = emails.select { |email| email.recipients.include?(admin.email) }
    assert_equal 1, alerts.length
    assert_equal [admin.email], alerts[0].recipients
    assert_includes alerts[0].subject_line, 'hourly limit'
    assert_includes alerts[0].text, "#{limit} searches were split by AI"
  end

  test "the split needs a listing with fields and some words, or the AI isn't asked" do
    covers_route 'POST /search/precise'
    calls = stub_chat(yoga_in_devon) do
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

  # Devon's box, as geocoding would give it, and a point in it
  DEVON = [[-4.7, 50.2], [-2.9, 51.25]].freeze
  IN_DEVON = [-3.5, 50.7].freeze

  # An event at coordinates (Gamla Stan, where test geocoding puts every place, unless given)
  def event_at(name, coordinates: nil, **attrs)
    create_event(name: name, prices: [0], **attrs).tap { |event| event.set(coordinates: coordinates) if coordinates }
  end

  test "a search of events with a place searches the rest of the words among the place's events, signed in or not" do
    covers_route 'GET /search'
    event_at('Yoga by the sea', coordinates: IN_DEVON)
    event_at('Yoga in the old town')
    event_at('Dance by the sea', coordinates: IN_DEVON)
    calls = Location.stub(:bounds_for, ->(place) { place == 'devon' ? DEVON : nil }) do
      stub_chat(yoga_in_devon) do
        visit '/search?q=yoga+in+devon&type=events'
        assert page.has_selector?('#search-split', text: 'Events matching yoga, near devon.')
        assert page.has_content?('Yoga by the sea')
        assert page.has_no_content?('Yoga in the old town')
        assert page.has_no_content?('Dance by the sea')
        # In the line under the search box, before the precise search options, which have what it applied
        assert page.has_selector?('#search-form p #search-split + a', text: 'See precise search options')
        assert page.has_link?('See precise search options', href: '/events?search=1&q=yoga&near=devon')

        # Signed in, the same, from the answer kept for the words
        sign_in(FactoryBot.create(:account))
        visit '/search?q=yoga+in+devon&type=events'
        assert page.has_selector?('#search-split', text: 'Events matching yoga, near devon.')
        assert page.has_no_content?('Yoga in the old town')
      end
    end
    assert_equal 1, calls.length
  end

  test 'the dates and online or in person the words name narrow the events searched' do
    covers_route 'GET /search'
    weekend = Time.zone.today + 30
    event_at('Breathwork online', location: 'Online', start_time: weekend.in_time_zone + 10.hours, end_time: weekend.in_time_zone + 11.hours)
    event_at('Breathwork online later', location: 'Online', start_time: (weekend + 10).in_time_zone + 10.hours, end_time: (weekend + 10).in_time_zone + 11.hours)
    event_at('Breathwork in person', start_time: weekend.in_time_zone + 10.hours, end_time: weekend.in_time_zone + 11.hours)
    answer = { 'q' => 'breathwork', 'near' => nil, 'from' => weekend.iso8601, 'to' => (weekend + 1).iso8601, 'online' => true, 'in_person' => false }
    stub_chat(answer) do
      visit '/search?q=online+breathwork+that+weekend&type=events'
      assert page.has_selector?('#search-split', text: "Events matching breathwork, from #{weekend.to_s(:short_no_year)} to #{(weekend + 1).to_s(:short_no_year)}, online.")
      assert page.has_content?('Breathwork online')
      assert page.has_no_content?('Breathwork online later')
      assert page.has_no_content?('Breathwork in person')
    end
  end

  test 'words that name only a place list the events there, soonest first' do
    covers_route 'GET /search'
    event_at('Later by the sea', coordinates: IN_DEVON, start_time: 40.days.from_now, end_time: 41.days.from_now)
    event_at('Sooner by the sea', coordinates: IN_DEVON, start_time: 35.days.from_now, end_time: 36.days.from_now)
    event_at('In the old town')
    Location.stub(:bounds_for, DEVON) do
      stub_chat(yoga_in_devon.merge('q' => '')) do
        visit '/search?q=events+in+devon&type=events'
        assert page.has_selector?('#search-split', text: 'All events near devon.')
        assert page.has_content?('Sooner by the sea')
        assert page.has_no_content?('In the old town')
        assert_operator page.text.index('Sooner by the sea'), :<, page.text.index('Later by the sea')
      end
    end
  end

  test "the words aren't split for one word, or when the AI gives nothing but the words" do
    event_at('Yoga in devon')
    calls = stub_chat(yoga_in_devon.merge('near' => nil)) do
      visit '/search?q=yoga&type=events'
      assert page.has_content?('Yoga in devon')

      visit '/search?q=yoga+in+devon&type=events'
      assert page.has_content?('Yoga in devon')
      assert page.has_no_selector?('#search-split')
      # Not split, so the link splits them when clicked
      assert page.has_selector?('a[data-method="post"]', text: 'See precise search options')
    end
    assert_equal 1, calls.length
  end

  test 'a search whose words the AI fails to split searches for all of them' do
    event_at('Yoga in devon')
    stub_chat(Faraday::TimeoutError) do
      visit '/search?q=yoga+in+devon&type=events'
      assert page.has_content?('Yoga in devon')
      assert page.has_no_selector?('#search-split')
    end
  end
end
