require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")

# The rules that split a search's words among a listing's fields. Where they're used is in precise_search_test.rb
class SearchQuerySplitterTest < ActiveSupport::TestCase
  # A Thursday
  TODAY = Date.new(2026, 12, 17)

  def split_words(query, type: 'events', today: TODAY)
    SearchQuerySplitter.split(query, type: type, today: today).symbolize_keys
  end

  # Each search with the fields it should be split into
  def assert_splits(searches, type: 'events')
    searches.each { |query, fields| assert_equal fields, split_words(query, type: type), query }
  end

  test 'a place is found after in or near, last or first, with the capitals and accents of its name' do
    assert_splits({
      'yoga in devon' => { q: 'yoga', near: 'Devon' },
      'psilocybin near Frome' => { q: 'psilocybin', near: 'Frome' },
      'sober rave brighton' => { q: 'sober rave', near: 'Brighton' },
      'Frome dance' => { q: 'dance', near: 'Frome' },
      'east london' => { q: '', near: 'East London' },
      'Seaford  East Sussex' => { q: '', near: 'Seaford East Sussex' },
      'dance stockton on tees' => { q: 'dance', near: 'Stockton-on-Tees' },
      'dance in the cotswolds' => { q: 'dance', near: 'Cotswolds' },
      'dance in sf' => { q: 'dance', near: 'San Francisco' },
      'retreat malaga' => { q: 'retreat', near: 'Malaga' }
    })
  end

  test "words that aren't a place stay together, as do names with a place in them" do
    ['Line in movement', 'yoga by the sea', 'the spirit of london', 'journey to peru', 'Londoners dance', 'julian vayne', 'This deep, between us'].each do |query|
      assert_equal({ q: query }, split_words(query))
    end
  end

  test "a place that's also a word or a surname counts only after in or near, or alone" do
    assert_splits({
      'sound bath' => { q: 'sound bath' },
      'Sophie bolton' => { q: 'Sophie bolton' },
      'sound bath in bath' => { q: 'sound bath', near: 'Bath' },
      'sound bath bristol' => { q: 'sound bath', near: 'Bristol' },
      'bath tomorrow' => { q: '', near: 'Bath', from: '2026-12-18', to: '2026-12-18' }
    })
  end

  test 'days are counted from today' do
    assert_splits({
      'yoga today' => { q: 'yoga', from: '2026-12-17', to: '2026-12-17' },
      'breathwork in london tomorrow' => { q: 'breathwork', near: 'London', from: '2026-12-18', to: '2026-12-18' },
      'yoga this weekend in totnes' => { q: 'yoga', near: 'Totnes', from: '2026-12-19', to: '2026-12-20' },
      'yoga next weekend' => { q: 'yoga', from: '2026-12-26', to: '2026-12-27' },
      'totnes next week' => { q: '', near: 'Totnes', from: '2026-12-21', to: '2026-12-27' },
      'yoga this month' => { q: 'yoga', from: '2026-12-17', to: '2026-12-31' },
      'yoga next month' => { q: 'yoga', from: '2027-01-01', to: '2027-01-31' },
      'dance thursday' => { q: 'dance', from: '2026-12-17', to: '2026-12-17' },
      'dance next thursday' => { q: 'dance', from: '2026-12-24', to: '2026-12-24' },
      'london next tuesday' => { q: '', near: 'London', from: '2026-12-22', to: '2026-12-22' },
      'Friday night dance' => { q: 'dance', from: '2026-12-18', to: '2026-12-18' }
    })
    # On a Sunday, the weekend is what's left of it
    assert_equal({ q: 'yoga', from: '2026-12-20', to: '2026-12-20' }, split_words('yoga this weekend', today: Date.new(2026, 12, 20)))
  end

  test 'dates and months with no year are the next to come' do
    assert_splits({
      'breathwork 9-10 jan' => { q: 'breathwork', from: '2027-01-09', to: '2027-01-10' },
      'dance 25th December' => { q: 'dance', from: '2026-12-25', to: '2026-12-25' },
      'dance on december 1' => { q: 'dance', from: '2027-12-01', to: '2027-12-01' },
      'dance 9 January 2028' => { q: 'dance', from: '2028-01-09', to: '2028-01-09' },
      'yoga in march' => { q: 'yoga', from: '2027-03-01', to: '2027-03-31' },
      'retreat december' => { q: 'retreat', from: '2026-12-17', to: '2026-12-31' }
    })
  end

  test "days and months that are part of a name, or don't exist, stay in the words" do
    ['Sunday Sessions', 'march for peace', 'women who march', 'dance 31 feb', "New Year's Eve"].each do |query|
      assert_equal({ q: query }, split_words(query))
    end
  end

  test 'the words can be in any language the site is in' do
    assert_splits({
      'Yoga in Köln morgen' => { q: 'Yoga', near: 'Köln', from: '2026-12-18', to: '2026-12-18' },
      'danse à Lyon vendredi prochain' => { q: 'danse', near: 'Lyon', from: '2026-12-18', to: '2026-12-18' },
      'tantra 9 de enero Madrid' => { q: 'tantra', near: 'Madrid', from: '2027-01-09', to: '2027-01-09' },
      'yoga em Lisboa amanhã' => { q: 'yoga', near: 'Lisboa', from: '2026-12-18', to: '2026-12-18' },
      'dans i Göteborg i helgen' => { q: 'dans', near: 'Göteborg', from: '2026-12-19', to: '2026-12-20' }
    })
  end

  test 'Portuguese weekdays can be typed with a hyphen or a space' do
    { 'segunda' => '2026-12-21', 'terça' => '2026-12-22', 'quarta' => '2026-12-23', 'quinta' => '2026-12-17', 'sexta' => '2026-12-18' }.each do |name, day|
      # Today is a Thursday, so the next one is a week later
      following = name == 'quinta' ? '2026-12-24' : day
      ["#{name}-feira", "#{name} feira"].each do |weekday|
        assert_splits({
          "yoga #{weekday}" => { q: 'yoga', from: day, to: day },
          "yoga na #{weekday}" => { q: 'yoga', from: day, to: day },
          "yoga próxima #{weekday}" => { q: 'yoga', from: following, to: following }
        })
      end
    end
  end

  test 'online and in person are fields of their own, and what the site lists is left out once something else is' do
    assert_splits({
      'online breathwork' => { q: 'breathwork', online: '1' },
      'in person in Lisbon' => { q: '', in_person: '1', near: 'Lisbon' },
      'stockholm events' => { q: '', near: 'Stockholm' },
      "what's on in totnes" => { q: '', near: 'Totnes' },
      'how do i host events' => { q: 'how do i host events' }
    })
  end

  test 'private sessions have no dates, so days stay in the words' do
    assert_splits({ 'massage in Bristol' => { q: 'massage', near: 'Bristol' }, 'massage tomorrow' => { q: 'massage tomorrow' } }, type: 'private_sessions')
  end

  test 'each place is listed once, as itself' do
    listed = (SearchQuerySplitter::PLACES + SearchQuerySplitter::AMBIGUOUS_PLACES)
    assert listed.all?(String)
    names = listed.map { |name| SearchQuerySplitter.normalise(name).tr('-', ' ') }
    assert_empty names.tally.select { |_, count| count > 1 }.keys
    listed.each { |name| assert_equal({ q: 'yoga', near: name }, split_words("yoga in #{name}")) }
  end
end
