require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")

# The Wheel of the Year page (app/views/wheel_of_the_year.erb): the eight festivals round the wheel, each with its text
# and dates, in the page's language
class WheelOfTheYearTest < ActiveSupport::TestCase
  include Capybara::DSL

  # The page opens the next festival by itself, and clicking the open one closes it, so on some dates a click on the
  # festival a test checks would close it. Opening one no test clicks makes the click open it whatever the date
  WITH_ANOTHER_FESTIVAL_OPEN = '/wheel-of-the-year#beltane'.freeze

  test 'a festival opens with its dates, text and traditions, in English' do
    covers_route 'GET /wheel-of-the-year'
    visit WITH_ANOTHER_FESTIVAL_OPEN
    assert page.has_css?('h1', text: 'Wheel of the Year')
    click_on 'Northern'
    find('.segment[data-id="samhain"]').click
    within('#panel-content') do
      assert page.has_text?('All Hallows · Ancestor Night')
      assert page.has_css?('.festival-type', text: /cross-quarter day/i) # in capitals
      assert page.has_text?('Traditionally 31st October · astronomical midpoint')
      assert page.has_text?('Samhain is the great hinge of the year')
      assert page.has_css?('.tradition-tag', text: 'Dumb Supper')
    end
    click_on 'Southern'
    assert page.has_text?('Traditionally 30th April – 1st May')
  end

  test 'the page, its festivals and their dates are in the browser\'s language' do
    page.driver.browser.headers.set('Accept-Language' => 'de')
    visit WITH_ANOTHER_FESTIVAL_OPEN
    assert page.has_css?('h1', text: 'Jahreskreis')
    assert page.has_css?('html[lang="de"]', visible: false)
    click_on 'Nord'
    find('.segment[data-id="imbolc"]').click
    within('#panel-content') do
      assert page.has_text?('Traditionell 1.–2. Februar · astronomische Mitte')
      assert page.has_text?('Imbolc bedeutet')
      assert page.has_css?('.detail-label', text: /\Abräuche\z/i) # in capitals
    end
    # The date on the panel and in the middle of the wheel take their month and day names from the locale
    assert page.has_css?('.panel-when strong', text: /\A[A-Z][a-z]+, \d+\. (Januar|Februar|März|April|Mai|Juni|Juli|August|September|Oktober|November|Dezember) \d{4}\z/)
    assert page.has_css?('.today-weekday', text: /\A(Sonntag|Montag|Dienstag|Mittwoch|Donnerstag|Freitag|Samstag)\z/)
    assert page.has_css?('.season-label', text: 'FRÜHLING')
  end
end
