require_relative '../test_config'
require_relative '../helpers/activity_applications_helpers'
require_relative '../helpers/recaptcha_helpers'

# What an activity's admins see of its applicants: what they gave on the application form, and the rest of their account
# only as its privacy settings allow; and applying signed out, with someone else's email included
class OrganisationsActivityApplicantPrivacyTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include ActivityApplicationsHelpers
  include RecaptchaHelpers

  BERLIN = [13.4, 52.5].freeze

  def create_person(privacy, **attrs)
    person = FactoryBot.create(:account)
    person.set(location: 'Berlin, Germany', coordinates: BERLIN, gender: 'Trans Woman', location_privacy: privacy, gender_privacy: privacy, has_signed_in: true, **attrs)
    person
  end

  def applicants_listed(**params)
    get "#{@activity.path}/applications", params
    assert last_response.ok?
    names = Nokogiri::HTML(last_response.body).css('table.table tr td:first-child').map { |td| td.text.strip }
    names.sort
  end

  def points_on_map
    get "#{@activity.path}/applications"
    JSON.parse(last_response.body[/const points = (.*)$/, 1])
  end

  # The CSV the background job emails to the account, as rows
  def applications_csv(account)
    attached = nil
    Mailer.stub(:deliver, ->(*, attachments:, **) { attached = attachments.fetch('applications.csv') }) do
      @activity.send_applications_csv_without_delay(account)
    end
    CSV.parse(attached, headers: true)
  end

  # ════════════════════════════════════════════════════════════════════════
  # In the browser
  # ════════════════════════════════════════════════════════════════════════

  test 'someone new applies signed out, and an admin sees the location and gender they gave, and not that of an account that hides its own' do
    covers 'events/activity-application-given-details@d12526'
    covers 'events/activity-application-account-privacy@998fe5'
    create_closed_activity
    hidden = create_person('Only me')
    application = application_by(hidden)

    visit "#{@activity.path}/apply"
    fill_in 'Full name', with: 'New Applicant'
    fill_in 'Email', with: 'new.applicant@example.com'
    fill_in 'Location', with: 'Lisbon, Portugal'
    select 'Non-binary', from: 'Gender'
    fill_in 'answers[0]', with: 'To learn'
    click_button 'Apply'
    assert page.has_content? 'Thanks for applying'
    applicant = Account.find_by(email: 'new.applicant@example.com')
    given = @activity.activity_applications.find_by(account: applicant)
    refute given.submitted_signed_out
    assert_equal 'People I follow', applicant.location_privacy

    sign_in(@account)
    visit "#{@activity.path}/applications"
    within('tr', text: 'New Applicant') do
      assert page.has_content? 'Lisbon, Portugal'
      assert page.has_content? 'Non-binary'
    end
    within('tr', text: hidden.name) do
      assert page.has_content? hidden.email
      assert page.has_no_content? 'Berlin'
      assert page.has_no_content? 'Trans Woman'
    end

    visit "#{@activity.path}/activity_applications/#{given.id}"
    assert page.has_content? 'Lisbon, Portugal'
    assert page.has_content? 'Non-binary'
    visit "#{@activity.path}/activity_applications/#{application.id}"
    assert page.has_content? "#{hidden.name}'s application"
    assert page.has_no_content? 'Berlin'
    assert page.has_no_content? 'Trans Woman'
  end

  test 'someone signed in applies as themselves, without being asked for their email, and can apply again' do
    create_closed_activity
    applicant = create_person('Only me')
    sign_in(applicant)

    2.times do
      visit "#{@activity.path}/apply"
      assert page.has_field? 'Full name'
      assert page.has_no_field? 'Email'
      fill_in 'answers[0]', with: 'To learn'
      click_button 'Apply'
      assert page.has_content? 'Thanks for applying'
    end

    applications = @activity.activity_applications.to_a
    assert_equal [applicant.id] * 2, applications.map(&:account_id)
    # The form shows them their own location and gender, so sending it gives them to the admins
    assert_equal ['Berlin, Germany'] * 2, applications.map(&:location)
    assert_equal ['Trans Woman'] * 2, applications.map(&:gender)
    refute applications.any?(&:submitted_signed_out)
  end

  # ════════════════════════════════════════════════════════════════════════
  # What admins see, through Rack and the models
  # ════════════════════════════════════════════════════════════════════════

  test "applying signed out with someone's email doesn't show the activity's admin what their account hides, on any page, filter, map or CSV" do
    covers 'events/activity-application-account-privacy@998fe5'
    covers_route 'POST /o/:organisation_slug/a/:slug/apply'
    covers_route 'GET /o/:organisation_slug/a/:slug/applications'
    covers_route 'GET /o/:organisation_slug/a/:slug/activity_applications/:activity_application_id'
    create_closed_activity
    hidden = create_person('Only me', gender: 'Cis Woman')
    open = create_person('Public', gender: 'Cis Woman')
    [hidden, open].each do |person|
      post "#{@activity.path}/apply", account: { name: 'x', email: person.email }, answers: { '0' => 'a' }, questions: { '0' => 'Why?' }
      assert_equal "#{@activity.path}/apply?applied=true", URI(last_response.location).request_uri
      assert @activity.activity_applications.find_by(account: person).submitted_signed_out
    end

    sign_in_with_rack(@account)
    assert_equal [hidden.name, open.name].sort, applicants_listed
    # Once each, for the one that shows them
    assert_equal 1, last_response.body.scan('Berlin, Germany').length
    assert_equal 1, Nokogiri::HTML(last_response.body).css('table.table td').map { |td| td.text.strip }.count('Cis Woman')
    assert_equal [open.name], applicants_listed(gender: 'Woman')
    assert_equal [], applicants_listed(gender: 'Man')
    assert_equal [hidden.name], applicants_listed(gender: 'Other')
    assert_equal [open.name], applicants_listed(location: '1')
    assert_equal 1, points_on_map.length

    { hidden => false, open => true }.each do |person, shown|
      get "#{@activity.path}/activity_applications/#{@activity.activity_applications.find_by(account: person).id}"
      assert last_response.ok?
      assert_equal shown, last_response.body.include?('Berlin')
      assert_equal shown, last_response.body.include?('Cis Woman')
    end

    rows = applications_csv(@account).index_by { |row| row['email'] }
    assert_equal [nil, nil], rows[hidden.email].values_at('location', 'gender')
    assert_equal ['Berlin, Germany', 'Cis Woman'], rows[open.email].values_at('location', 'gender')
  end

  test 'what an applicant gave shows in the CSV and filters whatever their privacy settings, in place of what their account says' do
    covers 'events/activity-application-given-details@d12526'
    create_closed_activity
    applicant = create_person('Only me')
    application_by(applicant, location: 'Lisbon, Portugal', gender: 'Man')
    sign_in_with_rack(@account)

    assert_equal [applicant.name], applicants_listed(gender: 'Man')
    assert_equal [], applicants_listed(gender: 'Other')
    assert_equal [applicant.name], applicants_listed(location: '1')
    assert_equal ['Lisbon, Portugal', 'Man'], applications_csv(@account).first.values_at('location', 'gender')
  end

  test 'the map shows applicants where they said they are, whatever their privacy settings, and otherwise only those whose location is public' do
    covers 'events/activity-application-map@719b55'
    covers_route 'GET /points/:model/:id'
    create_closed_activity
    Delayed::Job.delete_all
    Geocoder::Lookup::Test.add_stub('Lisbon, Portugal', [{ 'coordinates' => [38.72, -9.14] }])
    Geocoder::Lookup::Test.add_stub('Nowhere at all', [])
    people = { gave: 'Lisbon, Portugal', unknown: 'Nowhere at all', hidden: nil, public: nil }.to_h do |key, location|
      person = create_person(key == :public ? 'Public' : 'Only me', name: "Person #{key}")
      # As someone else could, so nothing of the account's may show in place of what was given
      application_by(person, location: location, submitted_signed_out: true)
      [key, person]
    end
    sign_in_with_rack(@account)
    assert_equal 1, points_on_map.length, 'Only the public one, until the given locations are looked up'

    run_jobs(:look_up_given_coordinates)
    points = points_on_map
    assert_equal 2, points.length
    popups = points.to_h do |point|
      get "/points/ActivityApplication/#{point['id']}"
      assert last_response.ok?
      [[point['lat'].round, point['lng'].round], last_response.body]
    end
    gave = popups.find { |(lat, _lng), _body| (lat - 38.72).abs < 2 }
    shown = popups.find { |(lat, _lng), _body| (lat - 52.5).abs < 2 }
    assert_includes gave.last, people[:gave].name
    assert_includes gave.last, 'Lisbon, Portugal'
    refute_includes gave.last, 'Berlin'
    assert_includes shown.last, people[:public].name
    assert_includes shown.last, 'Berlin, Germany'

    # The popups are for the activity's admins, even with an id from its map
    sign_in_with_rack(FactoryBot.create(:account))
    points.each do |point|
      get "/points/ActivityApplication/#{point['id']}"
      assert_equal 403, last_response.status
    end
  end

  test "a hidden location's popup is refused to the activity's admin when the applicant gave none" do
    covers_route 'GET /points/:model/:id'
    create_closed_activity
    hidden, open = %w[Only\ me Public].map { |privacy| application_by(create_person(privacy)) }
    sign_in_with_rack(@account)
    { hidden => 403, open => 200 }.each do |application, status|
      get "/points/ActivityApplication/#{CGI.escape(TokenEncryptor.encrypt("map:ActivityApplication:#{application.id}"))}"
      assert_equal status, last_response.status
    end
  end

  test "an application's coordinates are its account's, not looked up again, only when the applicant gave its location themselves" do
    create_closed_activity
    Geocoder::Lookup::Test.add_stub('Berlin, Germany', [{ 'coordinates' => [1.0, 2.0] }])
    themselves = application_by(create_person('Only me'), location: 'Berlin, Germany')
    perhaps_not = application_by(create_person('Only me'), location: 'Berlin, Germany', submitted_signed_out: true)
    run_jobs(:look_up_given_coordinates)
    assert_equal BERLIN, themselves.reload.given_coordinates
    assert_equal [2.0, 1.0], perhaps_not.reload.given_coordinates
  end

  test 'an account shows its own location and gender to the admins its privacy settings let see them' do
    covers 'events/activity-application-account-privacy@998fe5'
    create_closed_activity
    follower = create_person('People I follow')
    Follow.create!(follower: follower, followee: @account)
    stranger = create_person('People I follow')
    followed = create_person('People I follow')
    Follow.create!(follower: @account, followee: followed)
    unset = create_person(nil)
    address = create_person('Public', location: '1 Main Street, Berlin')
    people = [follower, stranger, followed, unset, address, create_person('Public'), create_person('Only me'), @account]
    @account.set(location: 'Berlin, Germany', gender: 'Man', location_privacy: 'Only me', gender_privacy: 'Only me')
    applications = people.map { |person| application_by(person) }
    site_admin = FactoryBot.create(:account)
    site_admin.set(admin: true)

    helpers = Dandelion::App.new!
    [@account, site_admin, FactoryBot.create(:account)].each do |viewer|
      details = ActivityApplication.details_shown_to(viewer, applications)
      people.zip(applications).each do |person, application|
        location, gender = %i[location gender].map { |field| person.reload.send(field) if helpers.viewable?(person, field, viewer: viewer) }
        location = nil if location&.match?(/[0-9]/) # as profiles do
        assert_equal({ location: location, gender: gender }, details[application.id].transform_values(&:presence))
      end
    end

    # A field that's shown only to its account when no privacy is set
    people.each { |person| person.set(date_of_birth: 30.years.ago.to_date, date_of_birth_privacy: person.gender_privacy) }
    expected = people.select { |person| helpers.viewable?(person.reload, :date_of_birth, viewer: @account) }
    refute_includes expected, unset
    assert_equal expected.map(&:id).sort, Account.and(:id.in => people.map(&:id)).field_shown_to(@account, :date_of_birth).pluck(:id).sort

    shown = ActivityApplication.details_shown_to(@account, applications)
    assert_equal 'Berlin, Germany', shown[applications[0].id][:location]
    assert_nil shown[applications[1].id][:location]
    assert_nil shown[applications[2].id][:location]
    assert_nil shown[applications[4].id][:location]
    assert_equal 'Trans Woman', shown[applications[4].id][:gender]
  end

  test 'listing more applicants takes no more queries to work out what to show of them' do
    create_closed_activity
    count = lambda do
      applications = @activity.activity_applications.includes(:account).to_a
      mongo_commands_during { ActivityApplication.details_shown_to(@account, applications) }.length
    end
    application_by(create_person('Public'))
    one = count.call
    assert_operator one, :>, 0
    3.times { application_by(create_person('Public')) }
    assert_equal one, count.call
  end

  # ════════════════════════════════════════════════════════════════════════
  # Applying, through Rack
  # ════════════════════════════════════════════════════════════════════════

  test 'signed out, an address with an application waiting is refused another, and the admins are emailed once' do
    create_closed_activity
    person = FactoryBot.create(:account)
    apply = -> { post "#{@activity.path}/apply", account: { name: 'x', email: person.email.upcase } }
    Delayed::Job.delete_all

    3.times { apply.call }
    assert_equal 1, @activity.activity_applications.count
    assert_equal 1, emails_sent_by_jobs(:send_notification, on: 'ActivityApplication').length

    # Once it's been decided, they can apply again, as they can to another activity meanwhile
    @activity.activity_applications.first.set(status: 'Rejected, contacted')
    apply.call
    assert_equal 2, @activity.activity_applications.count

    # The owner of the address isn't held up by an application someone else may have made
    sign_in_with_rack(person)
    apply.call
    assert_equal 3, @activity.activity_applications.count
    refute @activity.activity_applications.order('created_at asc').last.submitted_signed_out
  end

  test 'applying signed out checks recaptcha, and saves nothing when it fails, and applying signed in needs none' do
    create_closed_activity
    person = FactoryBot.create(:account)
    form_asks = lambda do
      with_env('RECAPTCHA_SITE_KEY' => 'site-key') { get "#{@activity.path}/apply" }
      last_response.body.include?('data-sitekey="site-key"')
    end
    assert form_asks.call
    calls = with_recaptcha do
      post "#{@activity.path}/apply", account: { name: 'Bot', email: 'bot@example.com' }
      post "#{@activity.path}/apply", account: { name: 'Bot', email: person.email }
    end
    assert_equal 2, calls.length
    assert_equal 0, @activity.activity_applications.count
    assert_nil Account.find_by(email: 'bot@example.com')

    sign_in_with_rack(person)
    calls = with_recaptcha { post "#{@activity.path}/apply", account: { name: 'Person' } }
    assert_empty calls
    refute form_asks.call
    assert_equal person, @activity.activity_applications.first.account
  end

  test "a forged application can't be made signed in for another account, change an email, or give what the form doesn't ask" do
    create_closed_activity(hide_location: true, hide_gender: true)
    other = FactoryBot.create(:account)
    person = FactoryBot.create(:account)
    email = person.email
    sign_in_with_rack(person)

    [other.email, 'unknown@example.com'].each do |forged|
      post "#{@activity.path}/apply", account: { email: forged, location: 'Atlantis', gender: 'Man' }, submitted_signed_out: '1'
      assert_equal "#{@activity.path}/apply?applied=true", URI(last_response.location).request_uri
    end
    applications = @activity.activity_applications.to_a
    assert_equal [person.id] * 2, applications.map(&:account_id)
    assert_equal [[nil, nil, false]], applications.map { |a| [a.location, a.gender, a.submitted_signed_out] }.uniq
    assert_equal email, person.reload.email
    assert_nil Account.find_by(email: 'unknown@example.com')
    %w[location gender given_coordinates submitted_signed_out].each { |field| assert_includes ActivityApplication.protected_attributes, field }
  end

  test 'applying signed out with no email goes back to the form' do
    create_closed_activity
    header 'Referer', "http://example.org#{@activity.path}/apply"
    [{}, { account: 'x' }, { account: { name: 'x' } }].each do |params|
      post "#{@activity.path}/apply", params
      assert_redirected_to "#{@activity.path}/apply"
    end
    assert_equal 0, @activity.activity_applications.count
  end
end
