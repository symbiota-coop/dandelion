require_relative '../test_config'

# The carousel buttons above an organisation's events listing, which filter it by carousel. Each works out its URL when
# clicked, so the page lists no URLs for other combinations of carousels for crawlers to request
class EventCarouselButtonsTest < ActiveSupport::TestCase
  include Capybara::DSL

  def setup_carousels
    create_organisation
    @breath = FactoryBot.create(:carousel, organisation: @organisation, name: 'Breath', button: true)
    @dance = FactoryBot.create(:carousel, organisation: @organisation, name: 'Dance', button: true)
    create_event(as: :breath_event, name: 'Morning breathwork').set(carousel_ids: [@breath.id])
    create_event(as: :dance_event, name: 'Evening dance').set(carousel_ids: [@dance.id])
  end

  # Waits for the listing at this query
  def assert_query(expected)
    assert page.has_current_path?(%r{\A/o/#{@organisation.slug}/events}) { |uri| Rack::Utils.parse_nested_query(uri.query) == expected }, "Expected the query #{expected}"
  end

  test 'carousel buttons add and remove their carousel from the listing' do
    setup_carousels
    visit "/o/#{@organisation.slug}/events"
    assert page.has_button?('Breath')
    assert page.has_no_css?('[data-full-href], [data-carousel-only-href], a[href*="carousel_ids"]')

    click_on 'Breath'
    assert_query('carousel_ids' => [@breath.id.to_s])
    assert page.has_css?('button.btn-primary', text: 'Breath')
    assert page.has_content?('Morning breathwork')
    assert page.has_no_content?('Evening dance')

    click_on 'Dance'
    assert_query('carousel_ids' => [@breath.id.to_s, @dance.id.to_s])
    assert page.has_css?('button.btn-primary', text: 'Dance')
    assert page.has_content?('Evening dance')

    click_on 'Breath'
    assert_query('carousel_ids' => [@dance.id.to_s])
    assert page.has_css?('button.btn-outline-primary', text: 'Breath')
    assert page.has_content?('Evening dance')
    assert page.has_no_content?('Morning breathwork')
  end

  test "a carousel button keeps the listing's other filters" do
    setup_carousels
    visit "/o/#{@organisation.slug}/events?search=1&q=morning&order=random&minimal=1&display=map&near="
    click_on 'Breath'
    assert_query('search' => '1', 'q' => 'morning', 'order' => 'random', 'minimal' => '1', 'display' => 'map', 'carousel_ids' => [@breath.id.to_s])
    assert page.has_css?('button.btn-primary', text: 'Breath')
  end

  test 'carousel buttons work from a link giving carousel_ids as a single value' do
    setup_carousels
    visit "/o/#{@organisation.slug}/events?carousel_ids=#{@breath.id}&q="
    assert page.has_css?('button.btn-primary', text: 'Breath')
    assert page.has_no_content?('Evening dance')

    click_on 'Dance'
    assert_query('carousel_ids' => [@breath.id.to_s, @dance.id.to_s])
    assert page.has_css?('button.btn-primary', text: 'Dance')
    assert page.has_content?('Morning breathwork')
    assert page.has_content?('Evening dance')
  end

  test 'carousel buttons work from a link giving carousel_ids by index' do
    setup_carousels
    visit "/o/#{@organisation.slug}/events?#{CGI.escape('carousel_ids[0]')}=#{@breath.id}&order=random"
    assert page.has_css?('button.btn-primary', text: 'Breath')
    assert page.has_no_content?('Evening dance')

    click_on 'Breath'
    assert_query('order' => 'random')
    assert page.has_css?('button.btn-outline-primary', text: 'Breath')
    assert page.has_content?('Morning breathwork')
    assert page.has_content?('Evening dance')
  end

  test 'the location filter keeps the carousels from a link giving carousel_ids as a single value' do
    setup_carousels
    @breath_event.set(local_group_id: FactoryBot.create(:local_group, organisation: @organisation, name: 'Stockholm').id)
    visit "/o/#{@organisation.slug}/events?carousel_ids=#{@breath.id}&order=random"
    assert page.has_css?('button.btn-primary', text: 'Breath')

    select 'Online', from: 'near'
    assert page.has_current_path?(%r{\A/o/#{@organisation.slug}/events}) { |uri|
      Rack::Utils.parse_nested_query(uri.query).slice('near', 'order', 'carousel_ids') == { 'near' => 'online', 'order' => 'random', 'carousel_ids' => [@breath.id.to_s] }
    }, 'Expected the listing near online, keeping the order and the carousel'
    assert page.has_css?('button.btn-primary', text: 'Breath')
  end
end

