require_relative '../test_config'

# A signed-out visitor whose listing results ListingConcurrencyLimit turns away (a 503 to the page's results XHR, while
# a crawl holds the organisation's listing slots) gets them once the listings are free: pagelets.js asks again after
# Retry-After, keeping the placeholders up meanwhile
class EventListingBusyRetryTest < ActiveSupport::TestCase
  include Capybara::DSL

  # Turns away the next listing XHRs, as many as are pushed onto REFUSALS, with the middleware's own busy response, but
  # with a Retry-After of a second so the test doesn't wait 10s
  module RefuseListingXhrs
    REFUSALS = Queue.new

    def call(env)
      if env['HTTP_X_REQUESTED_WITH'] == 'XMLHttpRequest' && limited?(env) && REFUSALS.pop(timeout: 0)
        status, headers, body = busy(env)
        return [status, headers.merge('retry-after' => '1'), body]
      end
      super
    end
  end
  ListingConcurrencyLimit.prepend(RefuseListingXhrs)

  teardown { RefuseListingXhrs::REFUSALS.clear }

  test "an organisation's listing results turned away as busy load when asked again after Retry-After" do
    create_event
    2.times { RefuseListingXhrs::REFUSALS << true }
    visit "/o/#{@organisation.slug}/events"
    assert page.has_content?(@event.name)
    assert_equal 0, RefuseListingXhrs::REFUSALS.size
  end
end
