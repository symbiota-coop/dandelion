require_relative '../test_config'
require_relative '../helpers/bookings_helpers'
require_relative '../helpers/orders_helpers'
require_relative '../helpers/recaptcha_helpers'
require_relative '../helpers/sign_in_helpers'

# The UI's language (Translation::LOCALES): the account's, the switcher's, or the browser's, and emails in each
# recipient's
class AccountLanguagesTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include BookingsHelpers
  include OrdersHelpers
  include RecaptchaHelpers
  include SignInHelpers

  test 'the language menu in the sidebar switches the page to Portuguese and back, and a signed in account keeps the choice' do
    covers_route 'POST /locale'
    account = FactoryBot.create(:account)
    sign_in account
    visit '/contact'
    find('#sidebar-more').click
    assert page.has_link?('Contact us')
    find('.sidebar-languages-toggle', text: 'English').click
    click_on 'Português'
    assert page.has_css?('html[lang="pt-PT"]', visible: false) # for screen readers and the browser's translation offer
    assert page.has_current_path?('/contact')
    find('#sidebar-more').click
    assert page.has_link?('Contacte-nos')
    assert_equal 'pt-PT', account.reload.locale
    find('.sidebar-languages-toggle', text: 'Português').click
    click_on 'English'
    assert page.has_css?('html[lang="en"]', visible: false)
    find('#sidebar-more').click
    assert page.has_link?('Contact us')
    assert_equal 'en', account.reload.locale
  end

  test 'the browser language picks the page language until an account or the switcher says otherwise' do
    header 'Accept-Language', 'nl-NL, pt-BR;q=0.9, en;q=0.5'
    get '/contact'
    assert_includes last_response.body, 'Contacte-nos'
    assert_includes last_response.headers['Vary'], 'Accept-Language'

    post '/locale', locale: 'en', return_to: '/contact'
    assert_equal 'http://example.org/contact', last_response.location
    get '/contact'
    assert_includes last_response.body, 'Contact us'

    account = FactoryBot.create(:account, locale: 'pt-PT')
    sign_in_with_rack account
    header 'Accept-Language', 'en'
    get '/contact'
    assert_includes last_response.body, 'Contacte-nos'
  end

  test 'the switcher refuses a language there is no translation for, and redirects only within the site' do
    account = FactoryBot.create(:account)
    sign_in_with_rack account
    post '/locale', locale: 'xx'
    assert_equal 400, last_response.status
    assert_nil account.reload.locale

    post '/locale', locale: 'pt-PT', return_to: '//evil.example/'
    assert_equal 'http://example.org/', last_response.location
    assert_equal 'pt-PT', account.reload.locale
  end

  test 'an account can only be given a language there is a translation for' do
    account = FactoryBot.create(:account)
    assert account.update(locale: 'pt-PT')
    assert_equal false, account.update(locale: 'xx')
    assert account.update(locale: '')
  end

  test 'each recipient gets an email in their own language, with its subject and body rendered in it' do
    english = FactoryBot.create(:account)
    portuguese = FactoryBot.create(:account, locale: 'pt-PT')
    assert_equal :en, I18n.locale
    emails = recorded_emails do
      Mailer.deliver(to: [english, portuguese], subject: -> { I18n.t('models.account_notifications.sign_in_code_subject') },
                     content: '<p>x</p>')
    end
    assert_equal 2, emails.length
    by_recipient = emails.to_h { |email| [email.recipients, email] }
    assert_equal 'Sign in code for Dandelion', by_recipient[[english.email]].subject_line
    assert_equal 'Código de início de sessão do Dandelion', by_recipient[[portuguese.email]].subject_line
  end

  test 'an account made while reading in another language keeps it, and one made in English follows the browser' do
    header 'Accept-Language', 'es'
    spanish = FactoryBot.build_stubbed(:account)
    with_recaptcha(skip_secret: 'right-secret') { post_new_account(spanish, recaptcha_skip_secret: 'right-secret') }
    assert_equal 'es', Account.find_by(email: spanish.email.downcase).locale

    header 'Accept-Language', 'en'
    english = FactoryBot.build_stubbed(:account)
    with_recaptcha(skip_secret: 'right-secret') { post_new_account(english, recaptcha_skip_secret: 'right-secret') }
    assert_nil Account.find_by(email: english.email.downcase).locale
  end

  test 'the booking confirmation is in the language of the buyer, whatever language the job runs in' do
    create_complete_order_with_ticket
    @attendee.set(locale: 'es')
    email = recorded_email { @order.send_tickets_without_delay }
    assert_equal [@attendee.email], email.recipients
    assert_equal "Entrada para #{@event.name}", email.subject_line
    assert_includes email.html, 'Hola'
  end

  test 'an email to addresses saved without a language, as an RSVP cancellation is, goes in each account language' do
    create_complete_order_with_ticket
    @attendee.set(locale: 'es')
    @order.destroy # by an organiser reading in English
    emails = emails_sent_by_jobs(:send_rsvp_cancelled_email)
    assert_equal [[@attendee.email]], emails.map(&:recipients)
    assert_equal "Se ha cancelado tu confirmación de asistencia a #{@event.name}", emails.first.subject_line
  end

  test 'an account without a language takes the visitor language, and one with a language keeps it' do
    account = FactoryBot.create(:account)
    I18n.with_locale(:es) { account.adopt_visitor_locale }
    assert_equal 'es', account.reload.locale
    I18n.with_locale(:fr) { account.adopt_visitor_locale }
    assert_equal 'es', account.reload.locale
  end

  test "the rich text editor's toolbar is in the page's language" do
    sign_in(FactoryBot.create(:account, locale: 'pt-PT'))
    visit '/g/new'
    # CKEditor calls European Portuguese pt (wysiwyg.js)
    assert page.has_css?('.ck-toolbar .ck-button__label', text: 'Negrito', visible: :all)
    assert page.has_no_css?('.ck-toolbar .ck-button__label', text: 'Bold', visible: :all)
  end

  test "Stripe's payment page is in the language the buyer booked in" do
    create_event(prices: [10], suggested_donation: 0)
    sign_in(FactoryBot.create(:account, locale: 'pt-PT'))
    visit "/e/#{@event.slug}"
    select 1, from: "quantities[#{@event.ticket_types.first.id}]"
    session_params = nil
    pay_by_card('Pagar £10.00') { |params| session_params = params }
    assert_equal 'pt', session_params[:locale]
  end

  test 'every language the UI is in has its own on Stripe Checkout, and one Stripe lacks is left to the browser' do
    assert_equal({ 'en' => 'en', 'de' => 'de', 'es' => 'es', 'fr' => 'fr', 'pt-PT' => 'pt', 'sv' => 'sv' },
                 Translation::LOCALES.keys.to_h { |locale| [locale, Translation.stripe_checkout_locale(locale)] })
    assert_equal 'pt-BR', Translation.stripe_checkout_locale('pt-BR')
    assert_equal 'auto', Translation.stripe_checkout_locale('cy')
  end
end
