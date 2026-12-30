require_relative '../test_config'

# Organisations need approving before Dandelion emails people in their own words (OrganisationEmailApproval): what
# approves them, and what's sent and refused until then
class OrganisationEmailApprovalTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods

  OWN_WORDS = '<p>Hi, <a href="https://example.com/x">our own words</a></p>'.freeze

  def create_unapproved_organisation(**)
    create_organisation(emails_approved_at: nil, **)
    refute @organisation.emails_approved?
    @organisation
  end

  # An event of the organisation's with its own words in every email, and a booking of it by @booker
  def create_booked_event
    create_event(prices: [0], name: 'Prize at www.example.org/win', location: 'https://example.com/place', feedback_questions: 'How was it?', reminder_hours_before: 24, ticket_email_title: 'Our own subject',
                 reminder_email_title: 'Our own subject', feedback_email_title: 'Our own subject', ticket_email_greeting: OWN_WORDS, extra_info_for_ticket_email: OWN_WORDS,
                 reminder_email_body: OWN_WORDS, feedback_email_body: OWN_WORDS)
    @booker = FactoryBot.create(:account)
    @order = @event.orders.create!(account: @booker, payment_completed: true)
    @ticket = @event.tickets.create!(account: @booker, order: @order, ticket_type: @event.ticket_types.first, payment_completed: true)
  end

  # The emails its attendees get: tickets, a ticket on its own, a reminder and a request for feedback
  def attendee_emails
    event = Event.find(@event.id)
    [
      recorded_emails { Order.find(@order.id).send_tickets_without_delay },
      recorded_emails { Ticket.find(@ticket.id).send_ticket_without_delay },
      recorded_emails { event.send_reminders_without_delay(:all) },
      recorded_emails { event.send_feedback_requests_without_delay(:all, true) }
    ].map { |emails| emails.find { |email| email.recipients.any? } }
  end

  # Stripe's account object, for one it has verified unless attributes says otherwise
  def with_stripe_account(**attributes, &)
    account = { 'id' => 'acct_new', 'charges_enabled' => true, 'payouts_enabled' => true, 'requirements' => { 'disabled_reason' => nil } }
    Stripe::Account.stub(:retrieve, account.merge(attributes.transform_keys(&:to_s)), &)
  end

  def with_gocardless_creditor(status, id: 'CR123', &)
    creditor = api_object(id: id, verification_status: status)
    client = api_object(creditors: api_object(list: api_object(records: [creditor])))
    GoCardlessPro::Client.stub(:new, client, &)
  end

  def with_gocardless_down(&)
    GoCardlessPro::Client.stub(:new, ->(*) { raise Faraday::ConnectionFailed, 'No connection' }, &)
  end

  def stripe_connection(account = 'acct_new')
    { 'stripe_user_id' => account }.to_json
  end

  test "until it's approved, its attendees get standard emails without its words, links or name" do
    covers 'organisations/email-approval-needed@9abc5f', 'organisations/email-approval-standard-emails@df18f4'
    create_unapproved_organisation(send_ticket_emails_from_organisation: true, extra_info_for_ticket_email: OWN_WORDS)
    create_booked_event

    emails = attendee_emails
    emails.each do |email|
      assert_equal [@booker.email], email.recipients
      refute_includes email.html, 'our own words'
      refute_includes email.html, 'example.com'
      refute_equal 'Our own subject', email.subject_line
      # Its name is shown, broken up so email apps don't link it
      refute_includes email.html + email.subject_line, 'www.example.org'
      assert_includes email.html.gsub('&zwnj;', '').delete("\u200C"), 'www.example.org/win'
      assert(email.attachment_names.none? { |name| name.end_with?('.ics') })
    end
    assert_includes emails.first.html, "/orders/#{@order.public_id}"
    assert_includes emails.second.html, "/tickets/#{@ticket.public_id}"

    @organisation.set(emails_approved_at: Time.now)
    attendee_emails.each do |email|
      assert_equal 'Our own subject', email.subject_line
      assert_includes email.html, 'https://example.com/x'
    end
  end

  test "until it's approved, its event admins can preview the standard reminder" do
    covers_route 'GET /e/:slug/reminder_email', 'GET /e/:slug/reminder_email_preview'
    create_unapproved_organisation
    create_booked_event
    date, times = @event.when_details_parts(@account.time_zone, with_zone: true)

    sign_in(@account)
    visit "#{@event.path}/reminder_email"
    within_frame(find('.email-preview-iframe-container iframe')) do
      assert page.has_content?('This is a reminder about')
      assert page.has_link?('View the event')
      assert page.has_content?(date)
      assert page.has_content?(times)
      assert page.has_no_content?('%recipient.')
      assert page.has_no_content?('our own words')
      # Its link to cancel is each attendee's own, so a preview has none
      assert page.has_no_link?('Cancel your RSVP')
    end
  end

  test "the pages its standard ticket emails link to show its own words, for a ticket without an order too" do
    covers 'organisations/email-approval-standard-emails@df18f4'
    covers_route 'GET /tickets/:id'
    create_unapproved_organisation
    create_booked_event
    gift = @event.tickets.create!(account: @booker, ticket_type: @event.ticket_types.first, complimentary: true)
    ["/orders/#{@order.public_id}", "/tickets/#{gift.public_id}"].each do |path|
      get path
      assert last_response.ok?, path
      assert_includes last_response.body, 'https://example.com/x'
      refute_includes last_response.body, '%recipient.token%'
    end

    unpaid = @event.tickets.create!(account: @booker, ticket_type: @event.ticket_types.first, complimentary: true)
    unpaid.set(payment_completed: false)
    [unpaid.public_id, 'made-up'].each do |id|
      get "/tickets/#{id}"
      assert_equal 404, last_response.status
    end
  end

  test "until it's approved, its mailer sends nothing, even a mail already queued" do
    covers 'organisations/email-approval-mailer@a05fab'
    create_unapproved_organisation
    create_booked_event
    pmail = Pmail.create!(account: @account, organisation: @organisation, from: 'Us <us@example.org>', subject: 'Hello', body: OWN_WORDS, to_option: "event:#{@event.id}")
    edit = "/pmails/#{pmail.id}/edit?event_id=#{@event.id}"

    sign_in_with_rack(@account)
    %i[send send_test].each do |button|
      emails = recorded_emails { post edit, pmail: { subject: 'Hello' }, button => 1 }
      assert_empty emails
      follow_redirect!
      assert_includes last_response.body, 'the organisation needs approval to email people first'
    end
    assert_nil pmail.reload.requested_send_at
    assert_empty(recorded_emails { pmail.send_pmail })
    assert_nil pmail.reload.sent_at
    assert_nil pmail.requested_send_at

    @organisation.set(emails_approved_at: Time.now)
    post edit, pmail: { subject: 'Hello' }, send: 1
    assert_includes recorded_email { run_jobs(:send_pmail) }.recipients, @booker.email
  end

  test "a mail to followers needs approval for the free gift, but not through its own Mailgun account" do
    covers 'organisations/email-approval-mailer@a05fab'
    create_unapproved_organisation
    @organisation.organisationships.create!(account: FactoryBot.create(:account))
    with_env('MAILGUN_FREE_SUBSCRIBER_LIMIT' => '1000') do
      pmail = Pmail.create!(account: @account, organisation: @organisation, from: 'Us <us@example.org>', subject: 'Hello', body: OWN_WORDS, to_option: 'everyone')
      refute pmail.sendable?
      @organisation.set(emails_approved_at: Time.now)
      assert Pmail.find(pmail.id).sendable?
      @organisation.set(emails_approved_at: nil, mailgun_api_key: 'key-test', mailgun_domain: 'mg.example.com')
      assert Pmail.find(pmail.id).sendable?
    end
  end

  test 'only a Stripe account that Stripe has verified approves it' do
    covers 'organisations/email-approval-by-provider@452f45'
    create_unapproved_organisation(stripe_connect_json: stripe_connection)
    [{ charges_enabled: false }, { payouts_enabled: false }, { requirements: { 'disabled_reason' => 'requirements.past_due' } }].each do |unverified|
      with_stripe_account(**unverified) { refute @organisation.check_email_approval!, unverified.inspect }
      refute @organisation.reload.emails_approved?
    end
    Stripe::Account.stub(:retrieve, ->(*) { raise Stripe::PermissionError, 'No access' }) { refute @organisation.check_email_approval! }

    with_stripe_account { Organisation.approve_emails_of_verified }
    assert @organisation.reload.emails_approved?
    assert_equal 'stripe:acct_new', @organisation.emails_approval_account
  end

  test 'only a GoCardless account that GoCardless has verified approves it, when its access token is saved' do
    covers 'organisations/email-approval-by-provider@452f45'
    create_unapproved_organisation
    with_gocardless_creditor('in_review') do
      @organisation.update!(gocardless_access_token: 'live_one')
      assert_equal 1, queued_jobs(:check_email_approval!).count
      run_jobs(:check_email_approval!)
    end
    refute @organisation.reload.emails_approved?
    with_gocardless_creditor('successful') do
      @organisation.update!(gocardless_access_token: 'live_two')
      run_jobs(:check_email_approval!)
    end
    assert @organisation.reload.emails_approved?
  end

  test 'connecting Stripe queues the check' do
    covers_route 'POST /organisations/stripe_connect'
    create_unapproved_organisation(stripe_pk: nil, stripe_sk: nil)
    sign_in_with_rack(@account)
    state = TokenVerifier.generate("stripe_connect_org:#{@organisation.id}:#{@account.id}", expires_in: STRIPE_CONNECT_OAUTH_STATE_EXPIRES_IN, purpose: STRIPE_CONNECT_OAUTH_STATE_PURPOSE)
    connection = Object.new
    json = stripe_connection
    connection.define_singleton_method(:post) { |*| Struct.new(:success?, :body).new(true, json) }
    with_stripe_account do
      Faraday.stub(:new, ->(*) { connection }) { post '/organisations/stripe_connect', state: state, code: 'ac_code' }
      run_jobs(:check_email_approval!)
    end
    assert @organisation.reload.emails_approved?
  end

  test 'its admins ask for approval, and a site admin approves it, in the settings' do
    covers 'organisations/email-approval-by-request@b7a7f8'
    covers_route 'POST /o/:slug/request_email_approval', 'POST /o/:slug/email_approval'
    create_unapproved_organisation
    site_admin = FactoryBot.create(:account)
    site_admin.set(admin: true)

    sign_in(@account)
    visit "#{@organisation.path}/edit#tab-emails"
    asked = recorded_emails do
      click_link 'Ask for approval'
      assert page.has_content?("we've been asked to approve your emails")
    end
    assert_equal([[site_admin.email]], asked.map(&:recipients))
    assert_includes asked.first.text, "#{@organisation.path}/edit#tab-emails"
    assert page.has_no_link?('Approve emails')
    # Asking again the same day doesn't email them again
    assert_empty(recorded_emails { refute Organisation.find(@organisation.id).request_email_approval!(@account) })

    sign_in(site_admin)
    visit "#{@organisation.path}/edit#tab-emails"
    told = recorded_emails do
      click_link 'Approve emails'
      assert page.has_content?('The organisation can email people in its own words.')
    end
    assert_equal([[@account.email]], told.map(&:recipients))
    assert @organisation.reload.emails_approved?
    assert page.has_no_link?('Ask for approval')
  end

  test 'only a site admin can approve or block it, and only its admins can ask' do
    covers_route 'POST /o/:slug/request_email_approval', 'POST /o/:slug/email_approval'
    create_unapproved_organisation
    sign_in_with_rack(@account)
    post "#{@organisation.path}/email_approval", approve: '1'
    refute @organisation.reload.emails_approved?
    assert_raises(RuntimeError) { post "#{@organisation.path}/edit", organisation: { emails_approved_at: Time.now.to_s } }
    refute @organisation.reload.emails_approved?

    sign_in_with_rack(FactoryBot.create(:account))
    post "#{@organisation.path}/request_email_approval"
    assert_nil @organisation.reload.emails_approval_requested_at

    site_admin = FactoryBot.create(:account)
    site_admin.set(admin: true)
    sign_in_with_rack(site_admin)
    post "#{@organisation.path}/email_approval", approve: '1'
    assert @organisation.reload.emails_approved?
    post "#{@organisation.path}/email_approval", approve: '0'
    refute @organisation.reload.emails_approved?
  end

  test 'blocking one blocks the others with its Stripe account, now and later' do
    create_organisation(stripe_connect_json: stripe_connection)
    sharing = FactoryBot.create(:organisation, stripe_connect_json: stripe_connection)
    other = FactoryBot.create(:organisation, stripe_connect_json: stripe_connection('acct_other'))
    @organisation.block_emails!
    refute @organisation.reload.emails_approved?
    refute sharing.reload.emails_approved?
    assert other.reload.emails_approved?

    # Nor does disconnecting it, and connecting it to a new organisation, get round it
    [@organisation, sharing].each { |organisation| organisation.set(stripe_connect_json: nil) }
    fresh = FactoryBot.create(:organisation, emails_approved_at: nil, stripe_connect_json: stripe_connection)
    with_stripe_account do
      refute fresh.check_email_approval!
      refute @organisation.check_email_approval!
    end
    fresh.set(stripe_connect_json: stripe_connection('acct_other'))
    with_stripe_account { assert fresh.check_email_approval! }
  end

  test 'blocking one no provider approved stops its GoCardless account approving another, whatever its access token' do
    # Approved by a site admin, and with a Stripe account too, which is also remembered
    create_organisation(gocardless_access_token: 'live_one', stripe_connect_json: stripe_connection)
    assert_nil @organisation.emails_approval_account
    with_gocardless_creditor('in_review') { @organisation.block_emails! }
    refute @organisation.reload.emails_approved?
    assert_equal %w[stripe:acct_new gocardless:CR123], @organisation.emails_blocked_accounts
    @organisation.set(gocardless_access_token: nil, stripe_connect_json: nil)

    fresh = FactoryBot.create(:organisation, emails_approved_at: nil, gocardless_access_token: 'live_two')
    with_gocardless_creditor('successful') do
      Organisation.approve_emails_of_verified
      refute fresh.reload.emails_approved?
    end
    with_gocardless_creditor('successful', id: 'CR456') { Organisation.approve_emails_of_verified }
    assert fresh.reload.emails_approved?
    refute @organisation.reload.emails_approved?

    connected = FactoryBot.create(:organisation, emails_approved_at: nil, stripe_connect_json: stripe_connection)
    with_stripe_account { refute connected.check_email_approval! }
  end

  test "blocking one blocks the others with its GoCardless access token, now and later, even if GoCardless can't be asked whose it is" do
    create_organisation(gocardless_access_token: 'live_one')
    sharing = FactoryBot.create(:organisation, gocardless_access_token: 'live_one')
    other = FactoryBot.create(:organisation, gocardless_access_token: 'live_two')
    unconnected = FactoryBot.create(:organisation)
    with_gocardless_down { @organisation.block_emails! }
    refute @organisation.reload.emails_approved?
    refute sharing.reload.emails_approved?
    assert other.reload.emails_approved?
    assert unconnected.reload.emails_approved?

    fresh = FactoryBot.create(:organisation, emails_approved_at: nil, gocardless_access_token: 'live_one')
    with_gocardless_creditor('successful') do
      refute fresh.check_email_approval!
      fresh.set(gocardless_access_token: 'live_two')
      assert fresh.check_email_approval!
    end
  end

  test 'blocking one with no payment account blocks no others, and approving it again forgets the accounts it was blocked with' do
    create_organisation
    other = FactoryBot.create(:organisation)
    @organisation.block_emails!
    refute @organisation.reload.emails_approved?
    assert other.reload.emails_approved?

    @organisation.set(gocardless_access_token: 'live_one')
    with_gocardless_creditor('successful') { @organisation.block_emails! }
    assert_equal ['gocardless:CR123'], @organisation.reload.emails_blocked_accounts
    @organisation.approve_emails!
    assert @organisation.reload.emails_approved?
    assert_nil @organisation.emails_blocked_accounts
    fresh = FactoryBot.create(:organisation, emails_approved_at: nil, gocardless_access_token: 'live_two')
    with_gocardless_creditor('successful') { assert fresh.check_email_approval! }
  end

  test "someone accepted to an activity isn't sent its own words until its organisation is approved" do
    create_unapproved_organisation
    activity = FactoryBot.create(:activity, organisation: @organisation, extra_info_for_acceptance_email: OWN_WORDS)
    html = -> { EmailHelper.html(:accepted, activity: Activity.find(activity.id)) }
    refute_includes html.call, 'our own words'
    @organisation.set(emails_approved_at: Time.now)
    assert_includes html.call, 'our own words'
  end
end
