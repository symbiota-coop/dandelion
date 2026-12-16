require_relative '../test_config'

# The UI's language (Translation::LOCALES): the account's, the switcher's, or the browser's, and emails in each
# recipient's
class AccountLanguagesTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods

  test 'the sidebar switches the page to Portuguese and back, and a signed in account keeps the choice' do
    covers_route 'POST /locale'
    account = FactoryBot.create(:account)
    sign_in account
    visit '/contact'
    assert page.has_link?('Contact us')
    click_on 'Português'
    assert page.has_link?('Contacte-nos')
    assert page.has_current_path?('/contact')
    assert_equal 'pt-PT', account.reload.locale
    click_on 'English'
    assert page.has_link?('Contact us')
    assert_equal 'en', account.reload.locale
  end

  test 'the browser language picks the page language until an account or the switcher says otherwise' do
    header 'Accept-Language', 'fr-FR, pt-BR;q=0.9, en;q=0.5'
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
end
