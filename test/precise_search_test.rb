require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")
require_relative 'helpers/private_sessions_helpers'

# Searches whose words are split among the listing's search fields (SearchQuerySplitter, whose rules are tested in
# search_query_splitter_test.rb): /search's events and private sessions, and its precise search options link
class PreciseSearchTest < ActiveSupport::TestCase
  include Capybara::DSL
  include PrivateSessionsHelpers

  test "the precise search options have the words split among the private sessions listing's fields" do
    visit '/search?q=massage+in+Lisbon&type=private_sessions'
    click_link 'See precise search options'
    assert page.has_field?('near', with: 'Lisbon')
    assert page.has_field?('private-sessions-search-q', with: 'massage')
  end

  test "organisations and gatherings have only words to search for, so their link isn't split" do
    %w[organisations gatherings].each do |type|
      visit "/search?q=yoga+in+devon&type=#{type}"
      assert page.has_selector?('.nav-tabs .nav-link.active')
      assert page.has_link?('See precise search options', href: "/#{type}?q=yoga%20in%20devon"), type
    end
  end

  test "a search too long to split, or with no words, still links to its listing" do
    long = "yoga #{'a' * 200} in devon"
    visit "/search?#{Rack::Utils.build_query(q: long, type: 'events')}"
    assert page.has_link?('See precise search options', href: "/events?search=1&q=#{ERB::Util.url_encode(long)}")
    visit '/search?type=events'
    assert page.has_link?('See precise search options', href: '/events?search=1')
  end

  # Devon's box, as geocoding would give it, and a point in it
  DEVON = [[-4.7, 50.2], [-2.9, 51.25]].freeze
  IN_DEVON = [-3.5, 50.7].freeze

  # An event at coordinates (Gamla Stan, where test geocoding puts every place, unless given)
  def event_at(name, coordinates: nil, **attrs)
    create_event(name: name, prices: [0], **attrs).tap { |event| event.set(coordinates: coordinates) if coordinates }
  end

  test "a search of events with a place searches the rest of the words among the place's events, without asking an AI" do
    covers_route 'GET /search'
    event_at('Yoga by the sea', coordinates: IN_DEVON)
    event_at('Yoga in the old town')
    event_at('Dance by the sea', coordinates: IN_DEVON)
    Location.stub(:bounds_for, ->(place) { place == 'Devon' ? DEVON : nil }) do
      OpenRouter.stub(:chat, ->(*, **) { flunk 'asked an AI' }) do
        visit '/search?q=yoga+in+devon&type=events'
        assert page.has_selector?('#search-split', text: 'Events matching yoga, near Devon.')
        assert page.has_content?('Yoga by the sea')
        assert page.has_no_content?('Yoga in the old town')
        assert page.has_no_content?('Dance by the sea')
        # In the line under the search box, before the precise search options, which have what it applied
        assert page.has_selector?('#search-form p #search-split + a', text: 'See precise search options')
        assert page.has_link?('See precise search options', href: '/events?search=1&q=yoga&near=Devon')
      end
    end
  end

  test 'the dates and online or in person the words name narrow the events searched' do
    covers_route 'GET /search'
    day = Time.zone.today + 30
    event_at('Breathwork online', location: 'Online', start_time: day.in_time_zone + 10.hours, end_time: day.in_time_zone + 11.hours)
    event_at('Breathwork online later', location: 'Online', start_time: (day + 10).in_time_zone + 10.hours, end_time: (day + 10).in_time_zone + 11.hours)
    event_at('Breathwork in person', start_time: day.in_time_zone + 10.hours, end_time: day.in_time_zone + 11.hours)
    visit "/search?q=online+breathwork+#{day.day}+#{Date::MONTHNAMES[day.month]}&type=events"
    assert page.has_selector?('#search-split', text: "Events matching breathwork, on #{day.to_s(:short_no_year)}, online.")
    assert page.has_content?('Breathwork online')
    assert page.has_no_content?('Breathwork online later')
    assert page.has_no_content?('Breathwork in person')
  end

  test 'words that name only a place list the events there, soonest first' do
    covers_route 'GET /search'
    event_at('Later by the sea', coordinates: IN_DEVON, start_time: 40.days.from_now, end_time: 41.days.from_now)
    event_at('Sooner by the sea', coordinates: IN_DEVON, start_time: 35.days.from_now, end_time: 36.days.from_now)
    event_at('In the old town')
    Location.stub(:bounds_for, DEVON) do
      visit '/search?q=events+in+devon&type=events'
      assert page.has_selector?('#search-split', text: 'All events near Devon.')
      assert page.has_content?('Sooner by the sea')
      assert page.has_no_content?('In the old town')
      assert_operator page.text.index('Sooner by the sea'), :<, page.text.index('Later by the sea')
    end
  end

  # A private session in person at coordinates
  def session_at(title, coordinates, **attrs)
    create_private_session(@offerer ||= FactoryBot.create(:account), title: title, tag_names: [], delivery: 'in_person', location: 'Somewhere', **attrs)
      .tap { |private_session| private_session.set(coordinates: coordinates) }
  end

  test "a search of private sessions with a place searches the rest of the words among the place's sessions" do
    covers_route 'GET /search'
    session_at('Massage by the sea', IN_DEVON)
    session_at('Massage in the old town', [18.07, 59.32])
    session_at('Coaching by the sea', IN_DEVON)
    session_at('Secret massage', IN_DEVON, secret: true)
    Location.stub(:bounds_for, ->(place) { place == 'Devon' ? DEVON : nil }) do
      visit '/search?q=massage+in+devon&type=private_sessions'
      assert page.has_selector?('#search-split', text: 'Private sessions matching massage, near Devon.')
      assert page.has_content?('Massage by the sea')
      assert page.has_no_content?('Massage in the old town')
      assert page.has_no_content?('Coaching by the sea')
      assert page.has_no_content?('Secret massage')
      assert page.has_link?('See precise search options', href: '/private_sessions?q=massage&near=Devon')
    end
  end

  test 'words that name only a place list the private sessions there, most vouched for first' do
    covers_route 'GET /search'
    session_at('Coaching by the sea', IN_DEVON).set(vouches_count: 2)
    session_at('Massage by the sea', IN_DEVON)
    session_at('Massage in the old town', [18.07, 59.32])
    Location.stub(:bounds_for, DEVON) do
      visit '/search?q=private+sessions+in+devon&type=private_sessions'
      assert page.has_selector?('#search-split', text: 'All private sessions near Devon.')
      assert page.has_content?('Massage by the sea')
      assert page.has_no_content?('Massage in the old town')
      assert_operator page.text.index('Coaching by the sea'), :<, page.text.index('Massage by the sea')
    end
  end

  test 'online or in person narrows the private sessions searched, one offered both ways being under each' do
    covers_route 'GET /search'
    session_at('Coaching face to face', IN_DEVON)
    session_at('Coaching both ways', IN_DEVON, delivery: 'either')
    create_private_session(@offerer, title: 'Coaching by video', delivery: 'online')
    visit '/search?q=online+coaching&type=private_sessions'
    assert page.has_selector?('#search-split', text: 'Private sessions matching coaching, online.')
    assert page.has_content?('Coaching by video')
    assert page.has_content?('Coaching both ways')
    assert page.has_no_content?('Coaching face to face')
    visit '/search?q=coaching+in+person&type=private_sessions'
    assert page.has_selector?('#search-split', text: 'Private sessions matching coaching, in person.')
    assert page.has_content?('Coaching face to face')
    assert page.has_content?('Coaching both ways')
    assert page.has_no_content?('Coaching by video')
  end

  test "one word isn't split, nor words that name no place, day or online" do
    event_at('Devon by the sea')
    ['devon', 'by the sea'].each do |q|
      visit "/search?#{Rack::Utils.build_query(q: q, type: 'events')}"
      assert page.has_content?('Devon by the sea'), q
      assert page.has_no_selector?('#search-split'), q
    end
  end
end
