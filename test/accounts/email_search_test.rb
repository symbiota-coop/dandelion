require_relative '../test_config'

# Searching people by email: only those who can see their emails can, so an email, or fragments of one, can't find
# whose it is
class AccountsEmailSearchTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods

  EMAIL = 'robin.attendee@gmail.com'.freeze
  EMAIL_SEARCHES = [EMAIL, '@gmail', 'n.attendee@gm'].freeze

  def email_searched_attendee
    @email_searched_attendee ||= FactoryBot.create(:account, name: 'Robin Attendee', email: EMAIL, has_signed_in: true)
  end

  # An event of an organisation @account admins, which attendee has an order and ticket for, and a facilitator, who
  # can't see attendees' emails as the event doesn't let all event admins see them
  def event_with_attendee
    create_event(prices: [0], show_emails: false)
    order = @event.orders.create!(account: email_searched_attendee, currency: @event.currency, value: 0, payment_completed: true)
    @event.tickets.create!(account: email_searched_attendee, order: order, ticket_type: @event.ticket_types.first, email: EMAIL, payment_completed: true)
    @facilitator = create_facilitator(@event)
    assert Event.email_viewer?(@event, @account)
    refute Event.email_viewer?(@event, @facilitator)
  end

  def search_results(path, query)
    visit "#{path}?q=#{CGI.escape(query)}"
    assert page.has_field?('q', with: query)
  end

  test 'signed out, accounts.json finds people by name but not by email' do
    covers_route 'GET /accounts'
    email_searched_attendee

    get '/accounts.json', q: 'Robin Att'
    results = JSON.parse(last_response.body)['results'].map { |result| result['text'] }
    assert_equal ["Robin Attendee (#{email_searched_attendee.username})"], results

    EMAIL_SEARCHES.each do |query|
      get '/accounts.json', q: query
      assert last_response.ok?
      assert_empty JSON.parse(last_response.body)['results'], "#{query} found the account"
    end
  end

  test "event admins who can't see emails can't search attendees by email, and those who can, can" do
    event_with_attendee
    paths = ["/e/#{@event.slug}/orders", "/e/#{@event.slug}/tickets", "/e/#{@event.slug}/check_in_list"]

    sign_in(@facilitator)
    paths.each do |path|
      search_results(path, 'Robin Att')
      assert page.has_content?('Robin Attendee'), "#{path} didn't find the attendee by name"
      EMAIL_SEARCHES.each do |query|
        search_results(path, query)
        assert page.has_no_content?('Robin Attendee'), "#{path} found the attendee by #{query}"
      end
    end

    sign_in(@account)
    paths.each do |path|
      EMAIL_SEARCHES.each do |query|
        search_results(path, query)
        assert page.has_content?('Robin Attendee'), "#{path} didn't find the attendee by #{query} for an email viewer"
      end
    end
  end

  test 'with only the check-in link, the check-in list finds attendees by name but not by email' do
    event_with_attendee
    secret = OpenSSL::HMAC.hexdigest('SHA256', ENV['CHECK_IN_SECRET'], "check_in:#{@event.id}")[0, 32]
    path = "/e/#{@event.slug}/check_in_list"
    # The link's secret, kept in the session (the scanner page it opens wants a camera, which the test browser lacks)
    visit "#{path}?secret=#{secret}"
    assert page.has_field?('q')

    search_results(path, 'Robin Att')
    assert page.has_content?('Robin Attendee')
    EMAIL_SEARCHES.each do |query|
      search_results(path, query)
      assert page.has_no_content?('Robin Attendee'), "the check-in link found the attendee by #{query}"
    end
  end

  test "an open gathering's members can't search its members or applicants by email, and its admins can search applicants" do
    create_gathering(privacy: 'open')
    @gathering.memberships.create!(account: email_searched_attendee)
    email_searched_attendee.set(email_privacy: 'Only me')
    applicant = FactoryBot.create(:account, name: 'Sam Applicant', email: 'sam.applicant@gmail.com')
    @gathering.mapplications.create!(account: applicant, status: 'pending')
    member = create_gathering_member(name: 'Viewer Person')
    members_path = "/g/#{@gathering.slug}/members"
    applications_path = "/g/#{@gathering.slug}/applications"
    applicant_searches = ['sam.applicant@gmail.com', '@gmail', 't@gm']

    sign_in(member)
    search_results(members_path, 'Robin Att')
    assert page.has_content?('Robin Attendee')
    search_results(applications_path, 'Sam App')
    assert page.has_content?('Sam Applicant')
    EMAIL_SEARCHES.each do |query|
      search_results(members_path, query)
      assert page.has_no_content?('Robin Attendee'), "a member found a member by #{query}"
    end
    applicant_searches.each do |query|
      search_results(applications_path, query)
      assert page.has_no_content?('Sam Applicant'), "a member found an applicant by #{query}"
    end

    sign_in(@account)
    applicant_searches.each do |query|
      search_results(applications_path, query)
      assert page.has_content?('Sam Applicant'), "a gathering admin didn't find an applicant by #{query}"
    end
  end
end
