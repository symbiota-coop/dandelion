require_relative '../test_config'
require_relative '../helpers/admin_pages_helpers'
require_relative '../helpers/pseudo_language_helpers'

# Every page admins see (AdminPagesHelpers), and the main pages everyone sees, show no text that isn't from app/locale,
# so every language gets all of it. The pages are shown in a pseudo-language (PseudoLanguageHelpers), so text left in
# plain letters came from somewhere else: a template, a helper or a script. erb_lint's UntranslatedText, the
# Dandelion/UntranslatedString cop and ESLint's rule find most of it in the code; this finds what they can't see, like
# text a helper builds
class TranslationUntranslatedPagesTest < ActiveSupport::TestCase
  include Capybara::DSL
  include AdminPagesHelpers
  include PseudoLanguageHelpers

  # The text on the page, hidden or not (menus, modals and tabs show it later), and in the attributes people read or
  # hear, that's untranslated
  def untranslated_text
    texts = page.evaluate_script(<<~JS)
      (function () {
        var SKIPPED = 'script, style, template, textarea, noscript, code, pre, .ck, [class*=a2a_], [id^=a2a], [translate=no], relative-time'
        var texts = []
        var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT)
        while (walker.nextNode()) {
          // CKEditor's toolbar (.ck) has its own translations, and none for this pseudo-language; translate="no" marks
          // what isn't words, like the environment's name; relative-time writes its text and title in the page's
          // language itself, with Intl; AddToAny's buttons and menu (a2a_) take their text from its own translations
          if (!walker.currentNode.parentElement.closest(SKIPPED)) texts.push(walker.currentNode.nodeValue)
        }
        document.querySelectorAll('[placeholder], [title], [alt], [aria-label], [data-bs-title], [data-confirm], input[type=submit][value]').forEach(function (element) {
          if (element.closest(SKIPPED)) return
          ['placeholder', 'title', 'alt', 'aria-label', 'data-bs-title', 'data-confirm'].forEach(function (name) { if (element.hasAttribute(name)) texts.push(element.getAttribute(name)) })
          if (element.matches('input[type=submit]')) texts.push(element.value)
        })
        texts.push(document.title)
        return texts
      })()
    JS
    untranslated(texts)
  end

  # What's untranslated on each of paths, as "path: text"
  def untranslated_on(paths)
    paths.flat_map do |path|
      visit path
      untranslated_text.map { |text| "#{path}: #{text}" }
    end
  end

  test 'the pages admins see show only text from app/locale' do
    create_records
    admin = FactoryBot.create(:account, admin: true)
    admin.set(locale: PSEUDO)
    in_pseudo_language do
      sign_in(admin)
      paths = admin_routes_for(site_admin: true).map { |route, file, _code, _before| visits(route, file, events: [@event]).first.first }
      untranslated = untranslated_on(paths.uniq)
      assert_empty untranslated, untranslated.join("\n")
    end
  end

  test 'the pages everyone sees show only text from app/locale, signed in or not' do
    create_records
    account = FactoryBot.create(:account)
    @event.orders.first.account.set(locale: nil)
    in_pseudo_language do
      visit '/'
      # As the language menu does, for a language that isn't in it
      page.execute_script("$('<form method=\"post\" action=\"/locale?locale=#{PSEUDO}&return_to=/\">').appendTo(document.body).submit()")
      assert page.has_css?("html[lang=#{PSEUDO}]", visible: false)
      public_paths = ['/', '/events', "/e/#{@event.slug}", "/o/#{@organisation.slug}", "/g/#{@gathering.slug}", '/accounts/new', '/accounts/sign_in', '/wheel-of-the-year']
      untranslated = untranslated_on(public_paths)
      account.set(locale: PSEUDO)
      sign_in(account)
      untranslated += untranslated_on(public_paths.first(5) + ['/accounts/edit', '/accounts/subscriptions', '/events/new', '/organisations/new'])
      assert_empty untranslated, untranslated.join("\n")
    end
  end

  test 'the site\'s other pages, and a signed in account\'s own, show only text from app/locale' do
    create_records
    account = FactoryBot.create(:account)
    account.set(locale: PSEUDO)
    in_pseudo_language do
      visit '/'
      page.execute_script("$('<form method=\"post\" action=\"/locale?locale=#{PSEUDO}&return_to=/\">').appendTo(document.body).submit()")
      assert page.has_css?("html[lang=#{PSEUDO}]", visible: false)
      # Not the policies (/privacy, /cookies, /terms) or the docs, which are in English only, or the books and films,
      # which are their titles
      public_paths = ['/contact', '/features', '/dandelion-vs-luma', '/organisations', '/gatherings', '/facilitators', '/donate',
                      "/o/#{@organisation.slug}/events", "/o/#{@organisation.slug}/a/#{@activity.slug}", "/o/#{@organisation.slug}/lg/#{@local_group.slug}",
                      "/u/#{account.username}"]
      untranslated = untranslated_on(public_paths)
      sign_in(account)
      untranslated += untranslated_on(["/u/#{account.username}", '/referrals', '/messages', '/notifications', '/birthdays', '/events/my', '/accounts/password',
                                       '/accounts/email', '/accounts/providers', '/accounts/delete', '/g/new'])
      assert_empty untranslated, untranslated.join("\n")
    end
  end
end
