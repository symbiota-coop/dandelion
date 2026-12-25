require_relative '../test_config'

# A gathering's rotas and timetables, used in the browser as its admin or a member would. Who may change them is in
# rotas_test.rb and timetables_test.rb
class GatheringRotaAndTimetableFeaturesTest < ActiveSupport::TestCase
  include Capybara::DSL

  test 'creating a rota with roles and slots, and a member signing up for a shift' do
    covers 'gatherings/video-shift-signup@8c93ae'
    covers_route 'POST /g/:slug/rslots/create'
    create_gathering(privacy: 'open')
    member = create_gathering_member
    sign_in(@account)
    visit gathering_path('/rotas/new')
    fill_in 'Name', with: 'Kitchen'
    click_button 'Create rota'
    assert page.has_field? placeholder: 'New role'
    rota = @gathering.rotas.find_by(name: 'Kitchen')

    find_field(placeholder: 'New role').fill_in(with: 'Cook').send_keys(:enter)
    assert page.has_link? 'Cook'
    find_field(placeholder: 'New slot').fill_in(with: 'Morning').send_keys(:enter)
    assert page.has_link? 'Morning'

    sign_in(member)
    visit gathering_path("/rotas/#{rota.id}")
    find("a[aria-label='Sign up']").click
    assert page.has_css? "img[alt='Member Person']"
    assert rota.shifts.find_by(account: member)
  end

  test 'creating a timetable, and a member proposing an activity and showing interest' do
    covers_route 'GET /g/:slug/tactivities/:id/attendees'
    covers_route 'POST /g/:slug/spaces/create'
    covers_route 'POST /g/:slug/tactivities/:id/attend'
    covers_route 'POST /g/:slug/tactivities/create'
    covers_route 'POST /g/:slug/tslots/create'
    create_gathering(privacy: 'open')
    member = create_gathering_member
    sign_in(@account)
    visit gathering_path('/timetables/new')
    fill_in 'Name', with: 'Workshops'
    click_button 'Create timetable'
    assert page.has_field? placeholder: 'New space'
    timetable = @gathering.timetables.find_by(name: 'Workshops')

    find_field(placeholder: 'New space').fill_in(with: 'Barn').send_keys(:enter)
    assert page.has_content? 'Barn'
    find_field(placeholder: 'New slot').fill_in(with: 'Saturday morning').send_keys(:enter)
    assert page.has_content? 'Saturday morning'

    sign_in(member)
    visit gathering_path("/timetables/#{timetable.id}")
    click_link 'Propose an activity'
    within('#propose-activity') do
      fill_in 'Activity name', with: 'Yoga'
      click_button 'Create activity'
    end
    assert page.has_content? 'Yoga'
    tactivity = timetable.tactivities.find_by(name: 'Yoga')

    click_link 'Interested'
    assert page.has_link? 'No longer interested'
    assert tactivity.attendances.find_by(account: member)
  end

  test "editing and deleting a rota and its roles and slots" do
    covers_route 'POST /g/:slug/roles/:id/destroy'
    covers_route 'POST /g/:slug/roles/:id/edit'
    covers_route 'POST /g/:slug/rotas/:id/destroy'
    create_gathering(privacy: 'open')
    rota = @gathering.rotas.create!(name: 'Kitchen', account: @account)
    Role.create!(name: 'Cook', rota: rota)
    Rslot.create!(name: 'Morning', rota: rota)
    sign_in(@account)
    visit gathering_path("/rotas/#{rota.id}")

    click_link 'Cook'
    within('#modal') do
      fill_in 'Name', with: 'Head cook'
      click_button 'Update role'
    end
    assert page.has_link? 'Head cook'
    click_link 'Morning'
    within('#modal') do
      fill_in 'Name', with: 'Early morning'
      click_button 'Update slot'
    end
    assert page.has_link? 'Early morning'

    click_link 'Head cook'
    within('#modal') { click_link_and_confirm 'Delete' }
    assert page.has_link? 'Early morning'
    assert page.has_no_link? 'Head cook'
    click_link 'Early morning'
    within('#modal') { click_link_and_confirm 'Delete' }
    assert page.has_link? 'Edit rota'
    assert page.has_no_link? 'Early morning'

    click_link 'Edit rota'
    fill_in 'Name', with: 'Kitchen shifts'
    click_button 'Update rota'
    assert page.has_content? 'Kitchen shifts'
    click_link 'Edit rota'
    click_link_and_confirm 'Delete'
    assert page.has_current_path?(gathering_path('/rotas'))
    assert_equal 0, @gathering.rotas.count
  end

  test 'editing and deleting a timetable and its activities' do
    covers_route 'GET /g/:slug/timetables'
    covers_route 'POST /g/:slug/tactivities/:id/destroy'
    covers_route 'POST /g/:slug/timetables/:id/destroy'
    create_gathering(privacy: 'open')
    timetable = @gathering.timetables.create!(name: 'Workshops', account: @account)
    timetable.tactivities.create!(name: 'Yoga', account: @account)
    sign_in(@account)
    visit gathering_path("/timetables/#{timetable.id}")

    # The activity's Edit, not the timetable's
    find("a[title='Edit']").click
    within('#modal') do
      fill_in 'Activity name', with: 'Morning yoga'
      click_button 'Update activity'
    end
    assert page.has_content? 'Morning yoga'
    find("a[title='Edit']").click
    within('#modal') { click_link_and_confirm 'Delete' }
    assert page.has_link? 'Edit timetable'
    assert page.has_no_content? 'Morning yoga'

    click_link 'Edit timetable'
    fill_in 'Name', with: 'Weekend workshops'
    click_button 'Update timetable'
    assert page.has_content? 'Weekend workshops'
    click_link 'Edit timetable'
    click_link_and_confirm 'Delete'
    assert page.has_current_path?(gathering_path('/timetables'))
    assert_equal 0, @gathering.timetables.count
  end

  test 'an admin schedules an activity by dragging it into a slot, and unschedules it' do
    covers 'gatherings/video-schedule-activity@396032'
    create_gathering(privacy: 'open')
    timetable = @gathering.timetables.create!(name: 'Workshops', account: @account)
    space = timetable.spaces.create!(name: 'Barn')
    tslot = timetable.tslots.create!(name: 'Saturday morning')
    tactivity = timetable.tactivities.create!(name: 'Yoga', account: @account)
    sign_in(@account)
    visit gathering_path("/timetables/#{timetable.id}")

    find(".tactivity[data-tactivity-id='#{tactivity.id}']").drag_to find(".tactivity-accept[data-tslot-id='#{tslot.id}'][data-space-id='#{space.id}']")
    assert page.has_css? ".tactivity-accept[data-tslot-id='#{tslot.id}'] .tactivity[data-tactivity-id='#{tactivity.id}']"
    assert_equal [tslot.id, space.id], [tactivity.reload.tslot_id, tactivity.space_id]

    visit gathering_path("/timetables/#{timetable.id}")
    click_link_and_confirm 'Unschedule'
    assert page.has_content? 'Unscheduled'
    assert_nil tactivity.reload.tslot_id
  end
end
