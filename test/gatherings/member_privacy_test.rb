require_relative '../test_config'
require_relative '../helpers/gatherings_helpers'

# What a gathering shows of its members' phones, dietary requirements and locations. Anyone can be added to a gathering
# by email without being asked, so being in one shares nothing beyond the account's own privacy: each member chooses
# what they share with the gathering's admins or everyone in it (POST /g/:slug/sharing)
class GatheringMemberPrivacyTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include GatheringsHelpers

  STOCKHOLM = [18.07, 59.33].freeze

  def rota_csv_rows
    get gathering_path("/rotas/#{@rota.id}.csv")
    assert_equal 200, last_response.status
    CSV.parse(last_response.body).to_h { |row| [row[0], row[1]] }
  end

  # The points the page gives a members map
  def map_points
    assert page.has_css?('a.active[aria-label="Map view"]')
    JSON.parse(page.html[/var points = (\[.*?\]);/, 1])
  end

  # The accounts a members map plots
  def map_account_ids
    map_points.map { |point| TokenEncryptor.decrypt(point['id']).split(':').last }.sort
  end

  test 'a member is asked what they share with a gathering, and chooses' do
    covers 'gatherings/members-choose-sharing@9b80b8'
    covers 'gatherings/sharing-asked@1fe5c1'
    covers_route 'GET /g/:slug/sharing'
    covers_route 'POST /g/:slug/sharing'
    create_gathering(privacy: 'closed')
    member = create_gathering_member(phone: '+447700900111', phone_privacy: 'Only me')

    sign_in(member)
    visit gathering_path
    click_link 'Choose what you share'
    assert page.has_content?('+447700900111')
    select 'Everyone in the gathering', from: 'Phone number'
    select "The gathering's admins", from: 'Dietary requirements'
    click_button 'Save'
    assert page.has_content?('Your choices were saved')
    assert page.has_no_link?('Choose what you share')
    membership = membership_of(member)
    assert_equal ['members', 'admins', nil], (%w[phone dietary_requirements location].map { |detail| membership.send("#{detail}_shared_with") })

    # The sidebar says what they share, and they can take it back
    link = find("a[href='#{gathering_path('/sharing')}']", text: 'Phone number (everyone)')
    assert_equal "Phone number (everyone)\nDietary requirements (admins)", link.text
    link.click
    assert page.has_select?('Phone number', selected: 'Everyone in the gathering')
    select 'Only who your profile shows it to (Only me)', from: 'Phone number'
    select 'No one else', from: 'Dietary requirements'
    click_button 'Save'
    assert page.has_content?('Your choices were saved')
    assert page.has_link?('Nothing beyond your profile')
    assert_nil membership.reload.phone_shared_with
  end

  test "only the member chooses what they share: not the gathering's admins, a site admin or anyone else" do
    covers 'gatherings/members-choose-sharing@9b80b8'
    covers_route 'POST /g/:slug/sharing'
    create_gathering(privacy: 'closed')
    member = create_gathering_member
    site_admin = FactoryBot.create(:account, admin: true)
    outsider = FactoryBot.create(:account)
    choices = { membership: { phone_shared_with: 'members' } }

    # An admin's choice is their own
    sign_in_with_rack(@account)
    post gathering_path('/sharing'), choices
    assert last_response.redirect?
    assert_equal 'members', membership_of(@account).phone_shared_with
    assert_nil membership_of(member).phone_shared_with

    [site_admin, outsider].each do |account|
      sign_in_with_rack(account)
      post gathering_path('/sharing'), choices
      assert last_response.redirect?
      assert_nil membership_of(account)
    end
    assert_nil membership_of(member).reload.phone_shared_with

    # Nor through a form: the fields can't be mass-assigned
    assert_raises(RuntimeError) { Dandelion::App.new!.mass_assigning({ 'phone_shared_with' => 'members' }, Membership) }

    sign_in_with_rack(member)
    post gathering_path('/sharing'), membership: { phone_shared_with: 'everyone' }
    assert_equal 400, last_response.status
    assert_nil membership_of(member).reload.phone_shared_with
    post gathering_path('/sharing'), choices
    assert_equal 'members', membership_of(member).reload.phone_shared_with
  end

  test "a rota's CSV shows a member's phone only to those they share it with or whom their profile shows it to" do
    covers 'gatherings/nothing-shared-by-joining@d98971'
    covers 'gatherings/sharing-applies@90fc29'
    covers_route 'GET /g/:slug/rotas/:id'
    create_gathering(privacy: 'closed')
    create_rota
    sharer = create_gathering_member(name: 'Sharing Person', phone: '+447700900111', phone_privacy: 'Only me')
    viewer = create_gathering_member(name: 'Viewer Person')
    Shift.create!(account: sharer, role: @role, rslot: @rslot, rota: @rota)
    assert_equal false, membership_of(sharer).added_without_applying

    # Joining shares nothing, with admins or anyone else
    [@account, viewer].each do |account|
      sign_in_with_rack(account)
      assert_equal 'Sharing Person', rota_csv_rows['Morning']
    end

    membership_of(sharer).set(phone_shared_with: 'admins')
    sign_in_with_rack(@account)
    assert_equal 'Sharing Person +447700900111', rota_csv_rows['Morning']
    sign_in_with_rack(viewer)
    assert_equal 'Sharing Person', rota_csv_rows['Morning']

    membership_of(sharer).set(phone_shared_with: 'members')
    assert_equal 'Sharing Person +447700900111', rota_csv_rows['Morning']

    # Their profile's privacy still shows it
    membership_of(sharer).set(phone_shared_with: nil)
    sharer.set(phone_privacy: 'Public')
    assert_equal 'Sharing Person +447700900111', rota_csv_rows['Morning']
  end

  test "a gathering's dietary requirements show a member's only to themselves and those they share them with" do
    covers 'gatherings/nothing-shared-by-joining@d98971'
    covers 'gatherings/sharing-applies@90fc29'
    covers_route 'GET /g/:slug/members'
    create_gathering(privacy: 'closed')
    create_gathering_member(name: 'Admins Person', dietary_requirements: 'Vegan').tap { |account| membership_of(account).set(dietary_requirements_shared_with: 'admins') }
    create_gathering_member(name: 'Everyone Person', dietary_requirements: 'Halal').tap { |account| membership_of(account).set(dietary_requirements_shared_with: 'members') }
    unshared = create_gathering_member(name: 'Unshared Person', dietary_requirements: 'No peanuts')

    sign_in(@account)
    visit gathering_path('/members?display=dietary_requirements')
    assert page.has_css?('table', text: 'Vegan')
    assert page.has_css?('table', text: 'Halal')
    assert page.has_no_content?('No peanuts')

    sign_in(unshared)
    visit gathering_path('/members?display=dietary_requirements')
    assert page.has_css?('table', text: 'Halal')
    assert page.has_css?('table', text: 'No peanuts')
    assert page.has_no_content?('Vegan')
  end

  test "a gathering's members map shows public locations, the viewer's own and those shared with them, and opens each" do
    covers 'gatherings/nothing-shared-by-joining@d98971'
    covers 'gatherings/sharing-applies@90fc29'
    covers_route 'GET /g/:slug/members'
    covers_route 'GET /points/:model/:id'
    create_gathering(privacy: 'closed')
    located = ->(name, privacy, shared = nil) { create_gathering_member(name: name, location_privacy: privacy, has_signed_in: true, coordinates: STOCKHOLM).tap { |account| membership_of(account).set(location_shared_with: shared) } }
    public_member = located.('Public Person', 'Public')
    follows_member = located.('Follows Person', 'People I follow')
    private_member = located.('Private Person', 'Only me')
    admins_member = located.('Admins Person', 'Only me', 'admins')
    everyone_member = located.('Everyone Person', 'Only me', 'members')
    @account.set(coordinates: nil)
    assert_equal false, @account.admin?

    sign_in(@account)
    visit gathering_path('/members?display=map')
    assert_equal [public_member, admins_member, everyone_member].map { |account| account.id.to_s }.sort, map_account_ids
    # Each at the centre of their hexagon, which the map draws as their area, not where they are
    coordinates = public_member.reload.coordinates
    assert_equal([coordinates] * 3, [public_member, admins_member, everyone_member].map { |account| account.reload.coordinates })
    hex = MapHexagons.hex(*coordinates, MapHexagons::SIZE)
    centre_lng, centre_lat = MapHexagons.point(hex, MapHexagons::SIZE)
    assert_equal [[centre_lat, centre_lng, MapHexagons.corners(hex, MapHexagons::SIZE)]] * 3, (map_points.map { |point| [point['lat'], point['lng'], point['corners']] })
    assert_operator (centre_lat - coordinates[1]).abs + (centre_lng - coordinates[0]).abs, :>, 0.001

    sign_in(private_member)
    visit gathering_path('/members?display=map')
    assert_equal [public_member, private_member, everyone_member].map { |account| account.id.to_s }.sort, map_account_ids

    # Each plotted point opens for them, and no other
    sign_in_with_rack(private_member) # rubocop:disable Dandelion/TestOneParadigm -- the map's popups are requests the page's script makes
    { public_member => 200, private_member => 200, everyone_member => 200, admins_member => 403, follows_member => 403 }.each do |account, status|
      get "/points/Account/#{TokenEncryptor.encrypt("map:Account:#{account.id}")}"
      assert_equal status, last_response.status, account.name
    end
  end

  test "a member who shares their location in a gathering shares its area on the map, not the location their profile hides" do
    covers 'gatherings/sharing-applies@90fc29'
    covers_route 'GET /points/:model/:id'
    create_gathering(privacy: 'closed')
    hidden = create_gathering_member(name: 'Hidden Person', location: 'Sodermalm', location_privacy: 'Public', hidden: true, has_signed_in: true)
    membership_of(hidden).set(location_shared_with: 'members')
    shown = create_gathering_member(name: 'Shown Person', location: 'Vasastan', location_privacy: 'Public', has_signed_in: true)
    viewer = create_gathering_member(name: 'Viewer Person')
    assert_equal 'Sodermalm', hidden.reload.location

    sign_in_with_rack(viewer)
    get "/points/Account/#{TokenEncryptor.encrypt("map:Account:#{hidden.id}")}"
    assert_equal 200, last_response.status
    assert_includes last_response.body, 'Hidden Person'
    refute_includes last_response.body, 'Sodermalm'

    get "/points/Account/#{TokenEncryptor.encrypt("map:Account:#{shown.id}")}"
    assert_includes last_response.body, 'Vasastan'
  end

  # An account whose email and phone are shown to the people it follows, as they are by default
  def account_with_phone(number)
    FactoryBot.create(:account, name: "Member #{number}", phone: "+4477009001#{number}", has_signed_in: true)
  end

  # Whether account's profile shows its email and phone to viewer
  def profile_shows(account, viewer)
    sign_in_with_rack(viewer)
    get "/u/#{account.username}"
    assert last_response.ok?
    [account.email, account.phone].map { |detail| last_response.body.include?(detail) }
  end

  test "whoever joins with the link sees no other member's email or phone, whether they joined before or after" do
    covers 'gatherings/open-joiners-dont-follow@71c565'
    covers_route 'POST /g/:slug/join'
    covers_route 'GET /g/:slug/members'
    create_gathering(privacy: 'open')
    @account.set(phone: '+447700900100', has_signed_in: true)
    before, joiner, after = %w[11 22 33].map { |number| account_with_phone(number) }
    [before, joiner, after].each do |account|
      sign_in_with_rack(account)
      post gathering_path('/join')
      assert membership_of(account)
    end

    [@account, before, after].each do |member|
      assert_equal [false, false], profile_shows(member, joiner), member.name
      assert_equal [false, false], profile_shows(joiner, member), member.name
    end
    sign_in_with_rack(joiner)
    get gathering_path('/members.csv')
    emails = CSV.parse(last_response.body, headers: true).to_h { |row| [row['name'], row['email']] }
    assert_equal({ @account.name => nil, before.name => nil, joiner.name => joiner.email, after.name => nil }, emails)

    # Someone who chooses to follow them shows them theirs
    Follow.create!(follower: before, followee: joiner)
    assert_equal [true, true], profile_shows(before, joiner)
  end

  test "members let in to a gathering see each other's email and phone, but not those of someone added without applying" do
    covers 'gatherings/let-in-members-follow@298ffd'
    covers_route 'POST /g/:slug/mapplications/:id/process'
    create_gathering(privacy: 'closed', fixed_threshold: 1)
    proposed, processed, added = %w[11 22 33].map { |number| account_with_phone(number) }
    @gathering.mapplications.create!(account: proposed, status: 'pending').verdicts.create!(type: 'proposer', account: @account)
    assert membership_of(proposed)

    mapplication = @gathering.mapplications.create!(account: processed, status: 'pending')
    @gathering.set(fixed_threshold: 0) # so the admin can accept it with no proposer
    sign_in_with_rack(@account)
    post gathering_path("/mapplications/#{mapplication.id}/process"), status: 'accepted'
    assert membership_of(processed)
    @gathering.memberships.create!(account: added, added_by: @account)

    assert_equal [true, true], profile_shows(proposed, processed)
    assert_equal [true, true], profile_shows(processed, proposed)
    assert_equal [true, true], profile_shows(processed, added)
    assert_equal [false, false], profile_shows(added, processed)
  end

  test "an application a magic number of 0 accepts at once shows the applicant no one's email or phone, nor members theirs" do
    covers 'gatherings/open-joiners-dont-follow@71c565'
    covers_route 'POST /g/:slug/apply'
    create_gathering(privacy: 'closed', fixed_threshold: 0)
    @account.set(phone: '+447700900100', has_signed_in: true)
    applicant = account_with_phone('11')
    sign_in_with_rack(applicant)
    post gathering_path('/apply')
    assert_equal 'accepted', membership_of(applicant).mapplication.status

    assert_equal [false, false], profile_shows(@account, applicant)
    assert_equal [false, false], profile_shows(applicant, @account)
  end

  # What joining did before members followed each other only once both were let in: each earlier member and whoever
  # joined followed each other, each but one added without applying
  def join_as_before(account, gathering = @gathering, **attrs)
    membership = gathering.memberships.create!(account: account, **attrs)
    gathering.memberships.and(:id.ne => membership.id).each do |member|
      Follow.create(follower: member.account, followee: account) unless member.added_without_applying
      Follow.create(follower: account, followee: member.account) unless membership.added_without_applying
    end
    membership
  end

  # Let in by its creator proposing their application
  def proposed_in(account, gathering = @gathering)
    gathering.mapplications.create!(account: account, status: 'pending').verdicts.create!(type: 'proposer', account: gathering.account)
    assert membership_of(account, gathering)
  end

  test "the follows joining with the link made go, and with them the joiner's view of the others' email and phone" do
    create_gathering(privacy: 'closed', fixed_threshold: 1)
    @account.set(phone: '+447700900100', has_signed_in: true)
    proposed, joiner = %w[11 22].map { |number| account_with_phone(number) }
    proposed_in(proposed)
    join_as_before(joiner)
    [@account, proposed].each do |member|
      assert_equal [true, true], profile_shows(member, joiner), member.name
      assert_equal [true, true], profile_shows(joiner, member), member.name
    end

    assert_equal 4, Follow.remove_made_by_joining_without_being_let_in!

    [@account, proposed].each do |member|
      assert_equal [false, false], profile_shows(member, joiner), member.name
      assert_equal [false, false], profile_shows(joiner, member), member.name
    end
    # Those between members let in stay
    assert_equal [true, true], profile_shows(@account, proposed)
    assert_equal [true, true], profile_shows(proposed, @account)
    assert_equal 0, Follow.remove_made_by_joining_without_being_let_in!
  end

  test "the follows a ticket buyer's joining made go, but not the buyer's own, nor those made before or long after" do
    create_gathering(privacy: 'closed', fixed_threshold: 1)
    @account.set(phone: '+447700900100', has_signed_in: true)
    earlier, refollower, buyer = %w[11 22 33].map { |number| account_with_phone(number) }
    [earlier, refollower].each { |account| proposed_in(account) }
    Follow.create!(follower: earlier, followee: buyer, created_at: 1.day.ago)
    membership = join_as_before(buyer, joined_by_ticket: true)
    assert_equal true, membership.added_without_applying
    Follow.create!(follower: buyer, followee: @account)
    Follow.find_by(follower: refollower, followee: buyer).destroy
    Follow.create!(follower: refollower, followee: buyer, created_at: membership.created_at + 2.hours)
    assert_equal [true, true], profile_shows(@account, buyer)

    assert_equal 1, Follow.remove_made_by_joining_without_being_let_in!

    assert_equal [false, false], profile_shows(@account, buyer)
    assert_equal [true, true], profile_shows(buyer, @account)
    assert_equal [true, true], profile_shows(earlier, buyer)
    assert_equal [true, true], profile_shows(refollower, buyer)
  end

  test 'the follows joining a gathering made stay between members let in together to another' do
    create_gathering(privacy: 'closed', fixed_threshold: 1)
    member = account_with_phone('11')
    open_gathering = FactoryBot.create(:gathering, account: member, privacy: 'open')
    join_as_before(@account, open_gathering)
    join_as_before(account_with_phone('22'), open_gathering)
    proposed_in(member)

    assert_equal 4, Follow.remove_made_by_joining_without_being_let_in!

    assert Follow.mutual(@account, member)
  end
end
