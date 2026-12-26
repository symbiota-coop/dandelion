require_relative '../test_config'

# The schema.org JSON-LD on an event's page, which search engines read
class EventStructuredDataTest < ActiveSupport::TestCase
  include Rack::Test::Methods

  def structured_data(event)
    get "/e/#{event.slug}"
    assert_equal 200, last_response.status
    JSON.parse(Nokogiri::HTML(last_response.body).at_css('script[type="application/ld+json"]').text)
  end

  test 'the place is named by the first part of the location that is not blank' do
    covers_route 'GET /e/:slug'
    create_event(location: 'The Hall, Quarteira, Portugal')
    create_event(as: :event1, location: ', Quarteira, Portugal')
    assert_equal ', Quarteira, Portugal', @event1.reload.location

    location = structured_data(@event)['location']
    assert_equal 'The Hall', location['name']
    assert_equal 'Quarteira, Portugal', location['address']['name']

    location = structured_data(@event1)['location']
    assert_equal 'Quarteira', location['name']
    assert_equal 'Portugal', location['address']['name']
  end

  test "the organizer's url is the organisation's website, or its page here without one" do
    covers_route 'GET /e/:slug'
    create_organisation(website: 'https://example.com/raaga')
    create_event
    assert_equal 'https://example.com/raaga', structured_data(@event)['organizer']['url']

    @organisation.update!(website: nil)
    assert_equal "#{ENV['BASE_URI']}/o/#{@organisation.slug}", structured_data(@event)['organizer']['url']
  end
end
