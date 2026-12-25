require_relative 'test_config'

# The tabs of the build forms for events, gatherings and organisations, which share build_tabs.js: a tab with a field
# left invalid can't be left until it's filled in, and a new gathering has Next buttons through its tabs
class BuildTabsTest < ActiveSupport::TestCase
  include Capybara::DSL

  # The tab of the build form that's showing
  def active_tab
    find('.tab-pane.active')[:id]
  end

  # Leaving the Basics tab (the block) with the name blank keeps it there, on the first invalid field; with the name and
  # any other fields fill_in_others fills, it goes on to next_tab
  def assert_kept_on_basics_until_named(name_field, next_tab, fill_in_others: -> {})
    assert_equal 'tab-basics', active_tab
    fill_in name_field, with: ''
    yield
    assert page.has_css?('.tab-pane.active#tab-basics')
    assert_equal true, evaluate_script('document.activeElement.matches(":invalid")')

    fill_in name_field, with: 'A name'
    fill_in_others.call
    yield
    assert page.has_css?(".tab-pane.active##{next_tab}")
  end

  test 'a new gathering stays on its Basics tab until it has a name, then Next goes on to Joining' do
    sign_in(FactoryBot.create(:account))
    visit '/g/new'
    # Every tab but the last has a Next button
    assert page.has_css?('#tab-payments a.next', visible: :all)
    assert page.has_no_css?('#tab-features a.next', visible: :all)
    assert_kept_on_basics_until_named('Name', 'tab-joining') { within('#tab-basics') { click_link 'Next' } }
  end

  test 'an organisation being edited stays on its Basics tab until it has a name' do
    create_organisation
    sign_in(@account)
    visit "/o/#{@organisation.slug}/edit"
    assert_kept_on_basics_until_named('Organisation name', 'tab-payments') { click_link 'Payments' }
  end

  test 'a new event stays on its Basics tab until it has a name' do
    create_organisation
    sign_in(@account)
    visit "/events/new?organisation_id=#{@organisation.id}"
    fill_in_times_and_place = lambda do
      execute_script %{$('#event_start_time').val('#{1.month.from_now.to_fs(:db_local)}')}
      execute_script %{$('#event_end_time').val('#{(1.month.from_now + 2.hours).to_fs(:db_local)}')}
      fill_in 'event_location', with: 'Online'
    end
    assert_kept_on_basics_until_named('Event title*', 'tab-description', fill_in_others: fill_in_times_and_place) { click_link 'Description' }
  end
end
