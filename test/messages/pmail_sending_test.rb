require_relative '../test_config'

# Who a mass email (Pmail) goes to, who may write and send one, and sending it once, now or later
class MessagesPmailSendingTest < ActiveSupport::TestCase
  include Rack::Test::Methods

  # Sends through the organisation's own Mailgun account, so mails to followers are always sendable
  def link_mailgun(organisation = @organisation)
    organisation.set(mailgun_api_key: 'key-test', mailgun_domain: 'mg.example.com')
  end

  def follower_of(organisation, **attrs)
    account = FactoryBot.create(:account)
    organisation.organisationships.create!(account: account, **attrs)
    account
  end

  def unsubscribe_from(organisation, account)
    organisation.organisationships.find_by(account: account).set_unsubscribed!(true)
  end

  # Local groups take in the organisation's followers who live in them (Organisationship#associate_with_relevant_local_groups!)
  def join_local_group(local_group, account, **attrs)
    local_group.local_groupships.find_or_create_by!(account: account).tap { |local_groupship| local_groupship.set(**attrs) if attrs.any? }
  end

  def recipients_of(pmail)
    recorded_email { pmail.send_pmail }.recipients.sort
  end

  def edit_path(pmail, scope = "organisation_id=#{@organisation.id}")
    "/pmails/#{pmail.id}/edit?#{scope}"
  end

  # Recipients

  test 'a mail to everyone goes to the subscribed followers, never to those who unsubscribed from the organisation or from everything' do
    create_organisation
    link_mailgun
    follower = follower_of(@organisation)
    unsubscribed_from_organisation = follower_of(@organisation)
    unsubscribe_from(@organisation, unsubscribed_from_organisation)
    unsubscribed_from_everything = follower_of(@organisation)
    unsubscribed_from_everything.set(unsubscribed: true)
    follower_of(FactoryBot.create(:organisation))
    FactoryBot.create(:account)
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')

    email = recorded_email { pmail.send_pmail }

    assert_equal [@account.email, follower.email].sort, email.recipients.sort
    assert_equal pmail.subject, email.subject_line
    # Tagged with the mail, so Mailgun's click webhook can find it
    assert_equal [pmail.id.to_s], email.tags
    # Each gets their own link to unsubscribe from this organisation
    assert_equal follower.organisation_unsubscribe_token_for(@organisation), email.variables[follower.email]['org_unsubscribe_token']
  end

  test 'mails to monthly donors and to everyone else split the subscribed followers between them' do
    create_organisation
    link_mailgun
    donation = { monthly_donation_method: 'GoCardless', monthly_donation_amount: 10, sent_monthly_donation_welcome: true }
    donor = follower_of(@organisation, **donation)
    unsubscribed_donor = follower_of(@organisation, **donation)
    unsubscribe_from(@organisation, unsubscribed_donor)
    follower = follower_of(@organisation)

    donors_pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'monthly_donors')
    others_pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'not_monthly_donors')

    assert_equal [donor.email], recipients_of(donors_pmail)
    assert_equal [@account.email, follower.email].sort, recipients_of(others_pmail)
  end

  test "a mail to an activity goes to its subscribed members, not to those who unsubscribed from it, the organisation or everything, nor to another activity's" do
    create_organisation
    link_mailgun
    activity = FactoryBot.create(:activity, organisation: @organisation)
    member = FactoryBot.create(:account)
    activity.activityships.create!(account: member)
    unsubscribed_from_activity = FactoryBot.create(:account)
    activity.activityships.create!(account: unsubscribed_from_activity, unsubscribed: true)
    unsubscribed_from_organisation = follower_of(@organisation)
    unsubscribe_from(@organisation, unsubscribed_from_organisation)
    activity.activityships.create!(account: unsubscribed_from_organisation)
    unsubscribed_from_everything = FactoryBot.create(:account, unsubscribed: true)
    activity.activityships.create!(account: unsubscribed_from_everything)
    FactoryBot.create(:activity, organisation: @organisation).activityships.create!(account: FactoryBot.create(:account))

    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: "activity:#{activity.id}")

    assert_equal [@account.email, member.email].sort, recipients_of(pmail)
  end

  test "a mail to a local group goes to its subscribed members, not to those who unsubscribed from it or the organisation, nor to another group's" do
    create_organisation
    link_mailgun
    local_group = FactoryBot.create(:local_group, organisation: @organisation)
    member = FactoryBot.create(:account)
    join_local_group(local_group, member)
    unsubscribed_from_group = FactoryBot.create(:account)
    join_local_group(local_group, unsubscribed_from_group, unsubscribed: true)
    unsubscribed_from_organisation = follower_of(@organisation)
    unsubscribe_from(@organisation, unsubscribed_from_organisation)
    join_local_group(local_group, unsubscribed_from_organisation)
    join_local_group(FactoryBot.create(:local_group, organisation: @organisation), FactoryBot.create(:account))

    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: "local_group:#{local_group.id}")

    # The organisation's creator lives in the group, so joined it on following the organisation
    assert_equal [@account.email, member.email].sort, recipients_of(pmail)
  end

  test "a mail to facilitators goes to the subscribed facilitators of the organisation's future events and admins of its activities, and no one else" do
    create_event
    link_mailgun
    facilitator = create_facilitator(@event)
    @organisation.organisationships.create!(account: facilitator)
    # Facilitators needn't follow the organisation to be among its facilitators
    unfollowing_facilitator = create_facilitator(@event)
    activity = FactoryBot.create(:activity, organisation: @organisation)
    activity_admin = FactoryBot.create(:account)
    activity.activityships.create!(account: activity_admin, admin: true)
    activity.activityships.create!(account: FactoryBot.create(:account))
    unsubscribed_from_organisation = create_facilitator(@event)
    @organisation.organisationships.create!(account: unsubscribed_from_organisation)
    unsubscribe_from(@organisation, unsubscribed_from_organisation)
    unsubscribed_from_everything = create_facilitator(@event, unsubscribed: true)
    create_event(as: :past_event, start_time: 2.days.ago, end_time: 1.day.ago)
    create_facilitator(@past_event)
    follower_of(@organisation)
    other_organisation = FactoryBot.create(:organisation)
    create_facilitator(FactoryBot.create(:event, organisation: other_organisation))
    FactoryBot.create(:activity, organisation: other_organisation).activityships.create!(account: FactoryBot.create(:account), admin: true)

    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'facilitators')

    email = recorded_email { pmail.send_pmail }
    # The activity's creator admins it
    assert_equal [@account.email, facilitator.email, unfollowing_facilitator.email, activity_admin.email].sort, email.recipients.sort
    assert_not_includes email.recipients, unsubscribed_from_everything.email
    assert_includes email.html, "You're receiving this email because you're a facilitator at #{@organisation.name}"
  end

  test 'a mail to a ticket group goes to its ticket holders, including tickets with only an email, and says so in its footer' do
    create_event
    ticket_group = @event.ticket_groups.create!(name: 'Backstage', capacity: 10)
    attendee = FactoryBot.create(:account)
    Ticket.create!(event: @event, account: attendee, ticket_type: FactoryBot.create(:ticket_type, event: @event, ticket_group: ticket_group, quantity: 10), price: 0)
    Ticket.create!(event: @event, ticket_type: ticket_group.ticket_types.first, price: 0, email: 'guest@example.com')
    other_ticket_type = FactoryBot.create(:ticket_type, event: @event, quantity: 10)
    Ticket.create!(event: @event, account: FactoryBot.create(:account), ticket_type: other_ticket_type, price: 0)
    Ticket.create!(event: @event, ticket_type: other_ticket_type, price: 0, email: 'other-guest@example.com')
    follower_of(@organisation)

    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: "ticket_group:#{ticket_group.id}")

    email = recorded_email { pmail.send_pmail }
    assert_equal [attendee.email, 'guest@example.com'].sort, email.recipients.sort
    assert_includes email.html, "You're receiving this email because you're in the Backstage ticket group for #{@organisation.name}'s event #{@event.name}"
  end

  test "a mail to an event's waitlist goes to those waiting for it, not another event's, and says so in its footer" do
    create_event(allow_ticket_type_waitlists: true)
    waiter = FactoryBot.create(:account)
    @event.waitships.create!(account: waiter)
    weekend = FactoryBot.create(:ticket_type, event: @event, quantity: 0, name: 'Weekend')
    TicketTypeWaitship.create!(ticket_type: weekend, account: FactoryBot.create(:account))
    create_event(as: :other_event)
    @other_event.waitships.create!(account: FactoryBot.create(:account))
    follower_of(@organisation)

    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: "waitlist:#{@event.id}")

    email = recorded_email { pmail.send_pmail }
    assert_equal [waiter.email], email.recipients
    assert_includes email.html, "You're receiving this email because you're on the waitlist for #{@organisation.name}'s event #{@event.name}"
  end

  test "a mail to a ticket type's waitlist goes to those waiting for that ticket type, not another's, and says so in its footer" do
    create_event(allow_ticket_type_waitlists: true)
    weekend = FactoryBot.create(:ticket_type, event: @event, quantity: 0, name: 'Weekend')
    weekend_waiter = FactoryBot.create(:account)
    TicketTypeWaitship.create!(ticket_type: weekend, account: weekend_waiter)
    TicketTypeWaitship.create!(ticket_type: FactoryBot.create(:ticket_type, event: @event, quantity: 0, name: 'Day'), account: FactoryBot.create(:account))
    @event.waitships.create!(account: FactoryBot.create(:account))

    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: "ticket_type_waitlist:#{weekend.id}")

    email = recorded_email { pmail.send_pmail }
    assert_equal [weekend_waiter.email], email.recipients
    assert_includes email.html, "You're receiving this email because you're on the Weekend waitlist for #{@organisation.name}'s event #{@event.name}"
  end

  test 'a mail sent to an activity tag before tags were removed goes to no one, and still lists' do
    covers_route 'GET /o/:slug/pmails'
    create_organisation
    link_mailgun
    activity = FactoryBot.create(:activity, organisation: @organisation)
    activity.activityships.create!(account: FactoryBot.create(:account))
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: "activity:#{activity.id}")
    # As such mails are stored: the ActivityTag class is gone
    pmail.set(recipient_kind: 'activity_tag', mailable_type: 'ActivityTag', mailable_id: BSON::ObjectId.new)
    pmail = Pmail.find(pmail.id)

    assert_nil pmail.mailable
    assert_equal 0, pmail.to.count
    sign_in_with_rack(@account)
    get "/o/#{@organisation.slug}/pmails"
    assert_equal 200, last_response.status
    assert_includes last_response.body, 'An activity tag (no longer available)'
  end

  test "a mail to an event's attendees goes to its ticket holders, including tickets with only an email, and not to its organisation's followers" do
    create_event
    ticket_type = FactoryBot.create(:ticket_type, event: @event, quantity: 10)
    attendee = FactoryBot.create(:account)
    Ticket.create!(event: @event, account: attendee, ticket_type: ticket_type, price: 0)
    Ticket.create!(event: @event, ticket_type: ticket_type, price: 0, email: 'guest@example.com')
    follower = follower_of(@organisation)
    create_event(as: :other_event)
    other_attendee = FactoryBot.create(:account)
    Ticket.create!(event: @other_event, account: other_attendee, ticket_type: FactoryBot.create(:ticket_type, event: @other_event, quantity: 10), price: 0)

    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: "event:#{@event.id}")

    recipients = recipients_of(pmail)
    assert_includes recipients, attendee.email
    assert_includes recipients, 'guest@example.com'
    assert_not_includes recipients, follower.email
    assert_not_includes recipients, other_attendee.email
  end

  test "a ticket holder's name reaches a mail without markup however it was stored, and Dandelion's own variables are unchanged" do
    create_event
    ticket_type = FactoryBot.create(:ticket_type, event: @event, quantity: 10)
    attendee = FactoryBot.create(:account)
    Ticket.create!(event: @event, account: attendee, ticket_type: ticket_type, price: 0)
    guest_ticket = Ticket.create!(event: @event, ticket_type: ticket_type, price: 0, email: 'guest@example.com')
    guest_ticket.set(name: '<img/src=https://example.com/i.png>Ada') # set skips validation, so sanitize_fields doesn't run
    assert_includes guest_ticket.reload.firstname, '<img'
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: "event:#{@event.id}", body: '<p>Hi %recipient.firstname%</p>')

    email = Mailgun::BatchMessage.new(Mailgun::Client.new('key'), 'example.com') # rubocop:disable Dandelion/MailgunDirect -- tests EmailHelper::RecipientVariables on a real BatchMessage, which sends nothing
    Mailgun::BatchMessage.stub(:new, email) { pmail.send_pmail }
    html = Array(email.message[:html]).last
    assert_includes html, 'Hi %recipient.firstname%'

    sent = EmailFields.replace_recipient_variables(html, email.recipient_variables['guest@example.com'])
    assert_includes sent, 'Hi img/src=https://example.com/i.pngada'
    assert_not_includes sent, '<img/src'

    variables = email.recipient_variables[attendee.email]
    assert_equal 'Activate your account', variables['view_or_activate']
    assert_equal attendee.id.to_s, variables['id']
    assert_equal attendee.firstname, variables['firstname']
  end

  test 'a mail can leave out the attendees of an event and the members of a local group' do
    create_event
    link_mailgun
    ticket_type = FactoryBot.create(:ticket_type, event: @event, quantity: 10)
    attendee = follower_of(@organisation)
    Ticket.create!(event: @event, account: attendee, ticket_type: ticket_type, price: 0)
    local_group = FactoryBot.create(:local_group, organisation: @organisation)
    group_member = follower_of(@organisation)
    join_local_group(local_group, group_member)
    follower = follower_of(@organisation)
    local_group.local_groupships.find_by(account: follower)&.destroy

    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone', event: @event, local_group: local_group)

    recipients = recipients_of(pmail)
    assert_includes recipients, follower.email
    assert_not_includes recipients, attendee.email
    assert_not_includes recipients, group_member.email
  end

  # Who may write and send

  test "only the organisation's admins can write, preview or send its mails, not its followers or event managers" do
    covers 'organisations/table-organisation-mailer@64db60'
    create_organisation
    link_mailgun
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')
    follower = follower_of(@organisation)
    event_manager = follower_of(@organisation, event_manager: true)

    [follower, event_manager].each do |account|
      sign_in_with_rack(account)
      get "/pmails/new?organisation_id=#{@organisation.id}"
      assert last_response.redirect?
      get "/pmails/#{pmail.id}/preview?organisation_id=#{@organisation.id}"
      assert last_response.redirect?
      assert_no_difference 'Pmail.count' do
        post "/pmails/new?organisation_id=#{@organisation.id}", pmail: { from: pmail.from, subject: 'Mine', body: 'Hi', to_option: 'everyone' }
      end
      email = recorded_email { post edit_path(pmail), pmail: { subject: 'Changed' }, send_test: 1 }
      assert_empty email.recipients
      post edit_path(pmail), pmail: { subject: 'Changed' }, send: 1
      assert last_response.redirect?
    end

    pmail.reload
    assert_not_equal 'Changed', pmail.subject
    assert_nil pmail.requested_send_at
    assert_equal 0, queued_jobs(:send_pmail).count
  end

  test "an organisation's admin can't reach another organisation's mails through their own" do
    create_organisation
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')
    other_admin = FactoryBot.create(:account)
    other_organisation = FactoryBot.create(:organisation, account: other_admin)
    link_mailgun(other_organisation)
    sign_in_with_rack(other_admin)
    scope = "organisation_id=#{other_organisation.id}"

    get edit_path(pmail, scope)
    assert_equal 404, last_response.status
    get "/pmails/#{pmail.id}/preview?#{scope}"
    assert_equal 404, last_response.status
    post edit_path(pmail, scope), pmail: { subject: 'Changed' }, send: 1
    assert_equal 404, last_response.status
    post "/pmails/#{pmail.id}/destroy?#{scope}"
    assert_equal 404, last_response.status
    get "/pmails/#{@organisation.id}/attachments?#{scope}"
    assert_equal 403, last_response.status

    pmail.reload
    assert_not_equal 'Changed', pmail.subject
    assert_nil pmail.requested_send_at
    assert_equal 0, queued_jobs(:send_pmail).count
  end

  test "a mail is saved to the organisation in the URL, whatever organisation or recipients the form names" do
    covers_route 'POST /pmails/new'
    create_organisation
    other_organisation = FactoryBot.create(:organisation)
    other_activity = FactoryBot.create(:activity, organisation: other_organisation)
    sign_in_with_rack(@account)

    post "/pmails/new?organisation_id=#{@organisation.id}", pmail: {
      from: "Admin <admin@#{ENV['DOMAIN']}>", subject: 'Forged', body: 'Hi', to_option: 'everyone',
      organisation_id: other_organisation.id, mailable_type: 'Activity', mailable_id: other_activity.id
    }

    pmail = Pmail.find_by(subject: 'Forged')
    assert_equal @organisation, pmail.organisation
    assert_equal 'everyone', pmail.recipient_kind
    assert_nil pmail.mailable

    # Nor can it name another organisation's activity as its recipients
    post edit_path(pmail), pmail: { to_option: "activity:#{other_activity.id}" }
    assert last_response.ok?
    assert_equal 'everyone', pmail.reload.recipient_kind
    assert_nil pmail.mailable
  end

  test "an activity's admin can mail its members, but not the organisation's followers, another activity's members or the organisation's own mails" do
    create_organisation
    activity = FactoryBot.create(:activity, organisation: @organisation)
    other_activity = FactoryBot.create(:activity, organisation: @organisation)
    activity_admin = FactoryBot.create(:account)
    activity.activityships.create!(account: activity_admin).set(admin: true)
    organisation_pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')
    sign_in_with_rack(activity_admin)
    scope = "activity_id=#{activity.id}"
    fields = { from: "Admin <admin@#{ENV['DOMAIN']}>", body: 'Hi' }

    post "/pmails/new?#{scope}", pmail: fields.merge(subject: 'Members', to_option: "activity:#{activity.id}")
    pmail = Pmail.find_by(subject: 'Members')
    assert_equal @organisation, pmail.organisation
    assert_equal activity, pmail.mailable

    assert_no_difference 'Pmail.count' do
      post "/pmails/new?#{scope}", pmail: fields.merge(subject: 'Everyone', to_option: 'everyone')
      post "/pmails/new?#{scope}", pmail: fields.merge(subject: 'Other activity', to_option: "activity:#{other_activity.id}")
    end
    post edit_path(pmail, scope), pmail: { to_option: 'everyone' }, send: 1
    assert_equal activity, pmail.reload.mailable
    assert_nil pmail.requested_send_at

    get edit_path(organisation_pmail, scope)
    assert_equal 404, last_response.status
    get "/pmails/new?activity_id=#{other_activity.id}"
    assert last_response.redirect?
  end

  test "a local group's admin can mail its members, but not the organisation's followers or the organisation's own mails" do
    create_organisation
    local_group = FactoryBot.create(:local_group, organisation: @organisation)
    group_admin = FactoryBot.create(:account)
    join_local_group(local_group, group_admin, admin: true)
    organisation_pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')
    sign_in_with_rack(group_admin)
    scope = "local_group_id=#{local_group.id}"
    fields = { from: "Admin <admin@#{ENV['DOMAIN']}>", body: 'Hi' }

    post "/pmails/new?#{scope}", pmail: fields.merge(subject: 'Members', to_option: "local_group:#{local_group.id}")
    assert_equal local_group, Pmail.find_by(subject: 'Members').mailable
    assert_no_difference 'Pmail.count' do
      post "/pmails/new?#{scope}", pmail: fields.merge(subject: 'Everyone', to_option: 'everyone')
    end
    get edit_path(organisation_pmail, scope)
    assert_equal 404, last_response.status
  end

  test "an event's organiser can mail its attendees, but not the organisation's followers or another event's attendees" do
    covers_route 'GET /pmails/new'
    create_event
    create_event(as: :other_event)
    organiser = FactoryBot.create(:account)
    @event.set(organiser_id: organiser.id)
    sign_in_with_rack(organiser)
    scope = "event_id=#{@event.id}"
    fields = { from: "Organiser <organiser@#{ENV['DOMAIN']}>", body: 'Hi' }

    post "/pmails/new?#{scope}", pmail: fields.merge(subject: 'Attendees', to_option: "event:#{@event.id}")
    assert_equal @event, Pmail.find_by(subject: 'Attendees').mailable
    assert_no_difference 'Pmail.count' do
      post "/pmails/new?#{scope}", pmail: fields.merge(subject: 'Everyone', to_option: 'everyone')
      post "/pmails/new?#{scope}", pmail: fields.merge(subject: 'Other event', to_option: "event:#{@other_event.id}")
    end
    get "/pmails/new?event_id=#{@other_event.id}"
    assert last_response.redirect?
  end

  # The params naming each kind of owner, the owner, and the to_option of a mail to its people
  def each_pmail_owner
    { organisation_id: [@organisation, 'everyone'],
      activity_id: [@activity, "activity:#{@activity.id}"],
      local_group_id: [@local_group, "local_group:#{@local_group.id}"],
      event_id: [@event, "event:#{@event.id}"] }.each do |param, (owner, to_option)|
      yield "#{param}=#{owner.id}", owner, to_option
    end
  end

  test "a mail written for an organisation, activity, local group or event is the organisation's, and sending or deleting it goes back to the owner's mails" do
    covers_route 'POST /pmails/new'
    covers_route 'POST /pmails/:pmail_id/edit'
    covers_route 'POST /pmails/:pmail_id/destroy'
    create_full_event_hierarchy
    link_mailgun
    sign_in_with_rack(@account)

    each_pmail_owner do |scope, owner, to_option|
      fields = { from: "Admin <admin@#{ENV['DOMAIN']}>", subject: "For the #{owner.class}", body: 'Hi', to_option: to_option }
      assert_difference 'Pmail.count', 1 do
        post "/pmails/new?#{scope}", pmail: fields
      end
      pmail = Pmail.find_by(subject: fields[:subject])
      assert_equal [@organisation, @account, to_option], [pmail.organisation, pmail.account, pmail.to_selected]
      assert_equal edit_path(pmail, scope), URI(last_response.location).request_uri

      post edit_path(pmail, scope), pmail: { subject: fields[:subject] }, send: 1
      assert_equal "#{owner.path}/pmails", URI(last_response.location).request_uri
      assert pmail.reload.requested_send_at

      draft = FactoryBot.create(:pmail, organisation: @organisation, to_option: to_option)
      post "/pmails/#{draft.id}/destroy?#{scope}"
      assert_equal "#{owner.path}/pmails", URI(last_response.location).request_uri
      assert_nil Pmail.find(draft.id)
    end
    assert_equal 4, queued_jobs(:send_pmail).count
  end

  test "someone who isn't an admin of the organisation, activity, local group or event can't write, send or delete its mails" do
    covers_route 'POST /pmails/new'
    covers_route 'POST /pmails/:pmail_id/edit'
    covers_route 'POST /pmails/:pmail_id/destroy'
    create_full_event_hierarchy
    link_mailgun
    sign_in_with_rack(follower_of(@organisation))

    each_pmail_owner do |scope, owner, to_option|
      pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: to_option, subject: 'Unchanged')
      assert_no_difference 'Pmail.count' do
        post "/pmails/new?#{scope}", pmail: { from: pmail.from, subject: 'Mine', body: 'Hi', to_option: to_option }
        assert_equal owner.path, URI(last_response.location).request_uri
        post edit_path(pmail, scope), pmail: { subject: 'Changed' }, send: 1
        assert_equal owner.path, URI(last_response.location).request_uri
        post "/pmails/#{pmail.id}/destroy?#{scope}"
        assert_equal owner.path, URI(last_response.location).request_uri
      end
      pmail.reload
      assert_equal 'Unchanged', pmail.subject
      assert_nil pmail.requested_send_at
    end
    assert_equal 0, queued_jobs(:send_pmail).count
  end

  # Sending

  test 'a test goes only to the admin sending it, marked as a test' do
    covers_route 'POST /pmails/:pmail_id/edit'
    create_organisation
    link_mailgun
    follower_of(@organisation)
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')
    sign_in_with_rack(@account)

    email = recorded_email { post edit_path(pmail), pmail: { subject: 'Hello' }, send_test: 1 }

    assert_equal [@account.email], email.recipients
    assert_match(/\AHello \[test sent /, email.subject_line)
    assert_nil pmail.reload.requested_send_at
    assert_equal 0, queued_jobs(:send_pmail).count
  end

  test 'sending queues the mail once, and it goes to its recipients once' do
    create_organisation
    link_mailgun
    follower = follower_of(@organisation)
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')
    sign_in_with_rack(@account)

    emails = recorded_emails { post edit_path(pmail), pmail: { subject: 'Hello' }, send: 1 }
    assert_empty emails
    assert last_response.redirect?
    assert pmail.reload.requested_send_at
    assert_equal 1, queued_jobs(:send_pmail).count

    # Sending again, from a second tab or a double click, neither queues it again nor cancels the queued send
    post edit_path(pmail), pmail: { subject: 'Hello' }, send: 1
    assert_equal 1, queued_jobs(:send_pmail).count

    emails = emails_sent_by_jobs(:send_pmail)
    assert_equal 1, emails.count
    assert_equal [@account.email, follower.email].sort, emails.first.recipients.sort

    # Once sent, it isn't sent again
    pmail.set(sent_at: Time.now)
    assert_empty(recorded_emails { pmail.send_pmail })
  end

  test 'a mail can be scheduled to send later, and rescheduled, only through its own Mailgun account and not to event attendees' do
    create_event
    link_mailgun
    follower = follower_of(@organisation)
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')
    sign_in_with_rack(@account)
    tomorrow = 1.day.from_now.change(sec: 0)

    post edit_path(pmail), pmail: { will_send_at: tomorrow.strftime('%Y-%m-%d %H:%M') }, send_later: 1
    assert_equal 1, queued_jobs(:send_pmail).count
    assert_equal tomorrow.to_i, queued_jobs(:send_pmail).first.run_at.to_i
    assert_nil pmail.reload.requested_send_at

    next_week = 1.week.from_now.change(sec: 0)
    post edit_path(pmail), pmail: { will_send_at: next_week.strftime('%Y-%m-%d %H:%M') }, send_later: 1
    assert_equal 1, queued_jobs(:send_pmail).count
    assert_equal next_week.to_i, queued_jobs(:send_pmail).first.run_at.to_i

    emails = emails_sent_by_jobs(:send_pmail)
    assert_equal [@account.email, follower.email].sort, emails.first.recipients.sort
    queued_jobs(:send_pmail).destroy_all

    # Without a time, nothing is scheduled
    unscheduled = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')
    post edit_path(unscheduled), pmail: { subject: 'No time' }, send_later: 1
    assert_equal 0, queued_jobs(:send_pmail).count

    # Nor without the organisation's own Mailgun account, nor to an event's attendees
    event_pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: "event:#{@event.id}")
    post edit_path(event_pmail), pmail: { will_send_at: tomorrow.strftime('%Y-%m-%d %H:%M') }, send_later: 1
    assert_equal 0, queued_jobs(:send_pmail).count
    @organisation.set(mailgun_api_key: nil)
    post edit_path(unscheduled), pmail: { will_send_at: tomorrow.strftime('%Y-%m-%d %H:%M') }, send_later: 1
    assert_equal 0, queued_jobs(:send_pmail).count
  end

  test "a sent mail can't be deleted" do
    covers_route 'POST /pmails/:pmail_id/destroy'
    create_organisation
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')
    pmail.set(sent_at: Time.now)
    sign_in_with_rack(@account)

    post "/pmails/#{pmail.id}/destroy?organisation_id=#{@organisation.id}"

    assert_equal 403, last_response.status
    assert Pmail.find(pmail.id)
  end

  # Mailgun's events API, answering these pages of recipients in turn and then an empty page, as Mailgun does
  class FakeMailgunEvents
    attr_reader :requests

    def initialize(pages)
      @pages = pages
      @requests = []
    end

    def get(params)
      @requests << params
      page
    end

    def next(params)
      @requests << params
      page
    end

    def page
      { 'items' => (@pages.shift || []).map { |recipient| { 'recipient' => recipient } } }
    end
  end

  test "resending a mail leaves out everyone Mailgun has already accepted it for, across pages of events, and still sends it to the rest" do
    create_organisation
    link_mailgun
    followers = Array.new(4) { follower_of(@organisation) }
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')
    events = FakeMailgunEvents.new([[followers[0].email], [followers[1].email, @account.email]])

    email = Mailgun::Events.stub(:new, events) { recorded_email { pmail.send_batch_message(check_already_sent: true) } }

    assert_equal [followers[2].email, followers[3].email].sort, email.recipients.sort
    # Asked only for this mail's accepted events, page after page until one came back empty
    assert_equal 3, events.requests.count
    assert(events.requests.all? { |params| params == { 'event' => 'accepted', 'tags' => pmail.id.to_s } })
  end

  test "an organisation's mail from an address off its Mailgun domain goes from the Mailgun domain, keeping the name, with replies to the address" do
    create_organisation
    link_mailgun
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone', from: 'Jo Bloggs <jo@elsewhere.org>')

    email = recorded_email { pmail.send_batch_message }
    assert_equal 'Jo Bloggs <mailer@mg.example.com>', email.sender
    assert_equal 'Jo Bloggs <jo@elsewhere.org>', email.reply_to_address

    # A from with no name goes from the bare mailer address
    pmail.set(from: 'jo@elsewhere.org')
    email = recorded_email { pmail.send_batch_message }
    assert_equal 'mailer@mg.example.com', email.sender
    assert_equal 'jo@elsewhere.org', email.reply_to_address

    # From the Mailgun domain or one it's a subdomain of, it goes as it is
    pmail.set(from: 'Jo Bloggs <jo@example.com>')
    email = recorded_email { pmail.send_batch_message }
    assert_equal 'Jo Bloggs <jo@example.com>', email.sender
    assert_nil email.reply_to_address
  end

  test 'with Signal set up, a mail to an event queues a Signal message to its recipients with a phone number, and none when nobody has one' do
    create_event
    ticket_type = FactoryBot.create(:ticket_type, event: @event, quantity: 10)
    with_phone = FactoryBot.create(:account, phone: '+44 7700 900000')
    without_phone = FactoryBot.create(:account)
    [with_phone, without_phone].each { |account| Ticket.create!(event: @event, account: account, ticket_type: ticket_type, price: 0) }
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: "event:#{@event.id}")
    signal_jobs = -> { queued_jobs(:send_signal_messages) }

    with_env('SIGNAL_API_URL' => 'https://signal.example.com', 'SIGNAL_PHONE_NUMBER' => '+15550000000') do
      recorded_email { pmail.send_batch_message }
      assert_equal 1, signal_jobs.call.count
      assert_equal [with_phone.id], signal_jobs.call.first.payload_object.args.first

      sent = []
      pmail.stub(:send_signal_message, ->(phones, message) { sent << [phones, message] }) do
        pmail.send_signal_messages_without_delay([with_phone.id, without_phone.id])
      end
      assert_equal [['+44 7700 900000']], sent.map(&:first)
      assert_includes sent.first.last, pmail.subject

      signal_jobs.call.destroy_all
      with_phone.set(phone: nil)
      recorded_email { pmail.send_batch_message }
      assert_equal 0, signal_jobs.call.count
    end

    # Without Signal set up, none
    with_phone.set(phone: '+44 7700 900000')
    recorded_email { pmail.send_batch_message }
    assert_equal 0, signal_jobs.call.count
  end

  # On the web

  test "an unsent mail can't be viewed on the web, even with its token" do
    covers_route 'GET /pmails/:pmail_id'
    create_organisation
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')

    get "/pmails/#{pmail.token}"
    assert_equal 404, last_response.status

    pmail.set(sent_at: Time.now)
    get "/pmails/#{pmail.token}"
    assert last_response.ok?
    assert_includes last_response.body, pmail.subject
  end

  test "clicks are counted per link, by device, without recipients' tokens, and only for the organisation's own mails" do
    create_organisation(mailgun_webhook_signing_key: 'organisation-key')
    pmail = FactoryBot.create(:pmail, organisation: @organisation, to_option: 'everyone')
    webhook = "/o/#{@organisation.slug}/mailgun_webhook"

    post webhook, mailgun_click_event(pmail, url: 'https://example.com/page?a=1&link_token=secret', key: 'organisation-key', device_type: 'mobile'), 'CONTENT_TYPE' => 'application/json'
    assert_equal 200, last_response.status
    post webhook, mailgun_click_event(pmail, url: 'https://example.com/page?a=1&sign_in_token=secret', key: 'organisation-key', device_type: 'desktop'), 'CONTENT_TYPE' => 'application/json'
    assert_equal 200, last_response.status

    assert_equal 1, pmail.pmail_links.count
    link = pmail.pmail_links.first
    assert_equal 'https://example.com/page?a=1', link.url
    assert_equal 2, link.clicks
    assert_equal 1, link.mobile_clicks
    assert_equal 1, link.desktop_clicks

    # Another organisation's mail, though signed with this organisation's key
    other_pmail = FactoryBot.create(:pmail, organisation: FactoryBot.create(:organisation), to_option: 'everyone')
    post webhook, mailgun_click_event(other_pmail, url: 'https://example.com/page', key: 'organisation-key'), 'CONTENT_TYPE' => 'application/json'
    assert_equal 404, last_response.status
    assert_equal 0, other_pmail.pmail_links.count
  end
end
