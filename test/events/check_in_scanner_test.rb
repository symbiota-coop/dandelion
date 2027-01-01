require_relative '../test_config'
require_relative '../helpers/orders_helpers'

# The check-in scanner's own script: what it does when the camera sees a ticket's QR code
class EventCheckInScannerTest < ActiveSupport::TestCase
  include Capybara::DSL
  include OrdersHelpers

  # A camera that sees code: getUserMedia gives a canvas's stream in place of the camera headless Chrome hasn't got,
  # and jsQR, which reads QR codes from its frames, finds code in the first frame of each page and nothing after. jsQR
  # is defined before the page loads, so the real one from the CDN can't replace it. Scripts given to
  # evaluate_on_new_document run on every page after, in order, so the fake is added once and each call after only
  # changes the code it sees
  def camera_seeing(code)
    unless @fake_camera
      page.driver.browser.evaluate_on_new_document(<<~JS)
        (function () {
          navigator.mediaDevices.getUserMedia = function () {
            const canvas = document.createElement('canvas')
            canvas.width = 64
            canvas.height = 64
            const context = canvas.getContext('2d')
            setInterval(function () { context.fillRect(0, 0, 1, 1) }, 50)
            return Promise.resolve(canvas.captureStream(10))
          }
          // A real camera's stream may play once the person allows it; a canvas's may only when muted
          const play = HTMLMediaElement.prototype.play
          HTMLMediaElement.prototype.play = function () {
            this.muted = true
            return play.call(this)
          }
          let seen = false
          const corner = { x: 0, y: 0 }
          const corners = { topLeftCorner: corner, topRightCorner: corner, bottomRightCorner: corner, bottomLeftCorner: corner }
          const fakeJsQR = function () {
            if (seen) return null
            seen = true
            return { data: window.cameraSees, location: corners }
          }
          Object.defineProperty(window, 'jsQR', { get: function () { return fakeJsQR }, set: function () {} })
        })()
      JS
      @fake_camera = true
    end
    page.driver.browser.evaluate_on_new_document("window.cameraSees = #{code.to_json}")
  end

  test 'scanning a ticket checks its holder in, and says who' do
    covers_route 'POST /e/:slug/check_in/:ticket_id'
    create_complete_order_with_ticket
    sign_in(@account)
    camera_seeing(@ticket.token)

    message = accept_alert { visit "/e/#{@event.slug}/check_in" }
    assert_equal "Checked in #{@attendee.name} #{@ticket.token} ✅", message
    assert_equal true, @ticket.reload.checked_in
  end

  test 'scanning a ticket already checked in, or a code that is no ticket, says so and checks no one in' do
    create_complete_order_with_ticket
    @ticket.set(checked_in: true)
    other = @order.tickets.create!(event: @event, account: @attendee, ticket_type: @event.ticket_types.first, price: 0)
    sign_in(@account)

    camera_seeing(@ticket.token)
    assert_equal('Already checked in ⛔️', accept_alert { visit "/e/#{@event.slug}/check_in" })

    camera_seeing('not-a-ticket')
    assert_equal('Ticket ID not found ⚠️', accept_alert { visit "/e/#{@event.slug}/check_in" })
    assert_equal false, other.reload.checked_in
  end

  test "a code that leads to another route posts nothing there as the person scanning" do
    create_complete_order_with_ticket
    follower = @organisation.organisationships.find_or_create_by!(account: @attendee)
    sign_in(@account)
    camera_seeing("../../../o/#{@organisation.slug}/organisationships/admin?organisationship[account_id]=#{@attendee.id}")

    assert_equal('Ticket ID not found ⚠️', accept_alert { visit "/e/#{@event.slug}/check_in" })
    refute follower.reload.admin
  end
end
