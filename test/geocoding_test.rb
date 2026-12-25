require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")

# The coordinates and time zone that accounts, organisations and events take from their location (Geocoded)
class GeocodingTest < ActiveSupport::TestCase
  LOCATED = { Account => { name: 'Ann', email: 'ann@example.com' }, Organisation => { name: 'Org' }, Event => { name: 'Event' } }.freeze

  # A record moved to Berlin, once validated with a stand-in for Google's time zone lookup
  def moved_to_berlin(model, look_up_zone)
    Geocoder::Lookup::Test.add_stub('Berlin, Germany', [{ 'coordinates' => [52.52, 13.405] }])
    record = model.new(location: 'Berlin, Germany', time_zone: 'Asia/Tokyo', **LOCATED[model])
    Timezone.stub(:lookup, look_up_zone) { record.valid? }
    assert_equal [13.405, 52.52], record.coordinates, model.name
    record
  ensure
    Geocoder::Lookup::Test.delete_stub('Berlin, Germany')
  end

  test 'a new location takes the time zone at its coordinates, looked up by latitude then longitude' do
    LOCATED.each_key do |model|
      asked = []
      look_up_zone = lambda { |*coordinates|
        asked << coordinates
        'Europe/Berlin'
      }
      assert_equal 'Europe/Berlin', moved_to_berlin(model, look_up_zone).time_zone, model.name
      assert_equal [[52.52, 13.405]], asked, model.name
    end
  end

  test "a new location doesn't keep the old one's time zone when Google refuses the lookup" do
    LOCATED.each_key do |model|
      asked = 0
      look_up_zone = lambda { |*|
        asked += 1
        raise Timezone::Error::Google, 'refused'
      }
      refute_equal 'Asia/Tokyo', moved_to_berlin(model, look_up_zone).time_zone, model.name
      assert_equal 1, asked, model.name
    end
  end
end
