require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")
require_relative 'helpers/private_sessions_helpers'

# The search modal from the sidebar's Search (layouts/application.erb, header_search.js), and the autocomplete JSON it reads
class SearchModalTest < ActiveSupport::TestCase
  include Capybara::DSL
  include PrivateSessionsHelpers

  def open_search_modal
    visit '/events'
    find('a[data-bs-target="#search-modal"]').click
    assert page.has_selector?('#search-modal.show')
  end

  test 'the search modal finds things as you type and opens what you pick' do
    covers_route 'GET /search'
    create_organisation(name: 'Juniper Collective')
    create_gathering(:public, name: 'Juniper Gathering')
    # One day, in Stockholm's zone, as the event's own zone gives its dates
    create_event(name: 'Juniper walk', location: 'Stockholm, Sweden', start_time: Time.utc(2027, 2, 17, 10), end_time: Time.utc(2027, 2, 17, 12))

    open_search_modal
    find('#header-search').send_keys('juniper')
    within('#search-modal-results') do
      assert page.has_link?('All results for juniper', href: '/search?q=juniper')
      assert page.has_selector?('.search-modal-result', text: "Juniper Collective\n0 followers")
      assert page.has_selector?('.search-modal-result', text: "Juniper Gathering\n1 member")
      assert page.has_selector?('.search-modal-result', text: "Juniper walk\nWed 17th Feb 2027")
      assert page.has_selector?('mark', text: 'Juniper', count: 3)
      click_on 'Juniper Collective'
    end
    assert page.has_current_path?("/o/#{@organisation.slug}")
  end

  test 'Enter in the search modal searches /search for the words, and the arrow keys pick a result to open' do
    create_organisation(name: 'Willow Circle')

    open_search_modal
    find('#header-search').send_keys('willow')
    assert page.has_selector?('#search-modal-results .search-modal-result', text: 'Willow Circle')
    assert page.has_selector?('#search-modal-results .search-modal-result.active', text: 'All results for willow')
    find('#header-search').send_keys(:enter)
    assert page.has_selector?('.nav-tabs .nav-link.active', text: 'Events')
    assert page.has_current_path?('/search?q=willow')

    open_search_modal
    find('#header-search').send_keys('willow')
    assert page.has_selector?('#search-modal-results .search-modal-result', text: 'Willow Circle')
    find('#header-search').send_keys(:down, :enter)
    assert page.has_content?('Willow Circle')
    assert page.has_current_path?("/o/#{@organisation.slug}")
  end

  test 'the search modal says who gives a private session and links a person to their profile' do
    sky = practitioner(username: 'sky_practitioner')
    private_session = create_private_session(sky, title: 'Rowan breathwork')
    FactoryBot.create(:account, name: 'Rowan Gardener', username: 'rowan_gardener', has_signed_in: true)

    open_search_modal
    find('#header-search').send_keys('rowan')
    within('#search-modal-results') do
      assert page.has_link?(href: "/ps/#{private_session.slug}", text: "Rowan breathwork\nSky Practitioner")
      assert page.has_link?(href: '/u/rowan_gardener', text: "Rowan Gardener\n@rowan_gardener")
    end
  end
end
