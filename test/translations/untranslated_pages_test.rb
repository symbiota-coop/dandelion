require_relative '../test_config'
require_relative '../helpers/admin_pages_helpers'

# Every page admins see (AdminPagesHelpers), and the main pages everyone sees, show no text that isn't from app/locale,
# so every language gets all of it. The pages are shown in a pseudo-language made from English, each letter of each
# translation swapped for an accented one ("Sávé"), so text left in plain letters came from somewhere else: a template,
# a helper or a script. Names and other data the records hold are plain too, so they're taken out first. erb_lint's
# UntranslatedText, the Dandelion/UntranslatedString cop and ESLint's rule find most of it in the code; this finds what
# they can't see, like text a helper builds
class TranslationUntranslatedPagesTest < ActiveSupport::TestCase
  include Capybara::DSL
  include AdminPagesHelpers

  PSEUDO = 'xx'.freeze
  # Each ASCII letter, and an accented one in its place
  ACCENTED = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ'.chars
                                                                  .zip('áƀçđéƒğħíĵķłṁñóṗʠřšŧúṽŵẋýžÁƁÇĐÉƑĞĦÍĴĶŁṀÑÓṖɊŘŠŦÚṼŴẊÝŽ'.chars).to_h.freeze
  # What a translation holds that isn't text: HTML tags and entities, %{values}, Mailgun's %recipient.x%, strftime's %x,
  # and the libraries' own placeholders (DataTables' _TOTAL_, Coloris' {s})
  NOT_TEXT = %r{</?[a-z][a-z0-9]*(\s[^<>]*)?/?>|&#?\w+;|%\{\w+\}|%recipient\.\w+%|%[-_0^#]?[a-zA-Z]|_[A-Z]+_|\{\w\}}

  # Text that's the same in every language, and why
  SAME_IN_EVERY_LANGUAGE = [
    'Dandelion', # the product's name
    'Symbiota', # the cooperative that runs it
    *Translation::LOCALES.values, # each language's own name for itself, in the language menu
    'Hex', # a colour format, beside RGB and HSL
    'GoCardless', 'Patreon', 'Stripe', 'PayPal', 'Mollie', 'Open Collective', 'Ethereum', 'Google', 'Bluesky', # services people
    # pay or sign in with
    'Base', 'Celo', 'Gnosis Chain', # blockchains, beside their currencies (USDC)
    *ALMANAC_FESTIVALS.map { |festival| festival[:name] }, # the Wheel of the Year's festivals, which keep their names
    # Countries, which the countries gem names in each of our languages (Account.countries), and so in English here
    *ISO3166::Country.all.map(&:to_s)
  ].freeze

  # Text that's left as English in this pseudo-language only, as it's made from English: its ordinals (1st), am and pm
  # and the English ordinal suffixes flatpickr adds
  ENGLISH_FORMATS = /\b\d+(st|nd|rd|th)\b|\b\d+(:\d\d)?\s?(am|pm|AM|PM)\b/
  # Codes rather than words: the ends of secrets (••••abcd), currencies (USD), time zones (CET), colour formats (RGB),
  # record ids
  CODES = /•+\S*|\b[A-Z]{2,}\b|\b\h{24}\b|\b\h{4}…\h{4}\b/

  def self.accent(value)
    case value
    when String then value.gsub(/(#{NOT_TEXT})|[A-Za-z]/o) { Regexp.last_match(1) || ACCENTED[Regexp.last_match(0)] }
    when Hash then value.transform_values { |each| accent(each) }
    when Array then value.map { |each| accent(each) }
    else value
    end
  end

  setup do
    I18n.backend.send(:init_translations) unless I18n.backend.initialized?
    @available_locales = I18n.available_locales
    # First, as I18n stores no translations for a language it doesn't have
    I18n.available_locales += [PSEUDO.to_sym]
    I18n.backend.store_translations(PSEUDO, self.class.accent(I18n.backend.send(:translations)[:en]))
  end

  teardown do
    I18n.available_locales = @available_locales
  end

  # The pseudo-language counts as one of ours while the block runs: in set_locale, and for POST /locale
  def in_pseudo_language(&)
    locale = Translation.method(:locale?)
    Translation.stub(:locale?, ->(value) { value.to_s == PSEUDO || locale.call(value) }, &)
  end

  # Every string the records hold, longest first: names, descriptions, emails, codes and the like
  def data
    @data ||= Mongoid.default_client.collections.flat_map { |collection| collection.find.flat_map { |document| strings_in(document) } }
                     .push(*SAME_IN_EVERY_LANGUAGE).uniq.select { |text| text.match?(/[A-Za-z]{2}/) }.sort_by { |text| -text.length }
  end

  def strings_in(value)
    case value
    when String then [value, *value.split(/\s*\n\s*/)].map(&:strip)
    when Hash, BSON::Document then value.values.flat_map { |each| strings_in(each) }
    when Array then value.flat_map { |each| strings_in(each) }
    else []
    end
  end

  # The text on the page, hidden or not (menus, modals and tabs show it later), and in the attributes people read or
  # hear, less the records' data, URLs and email addresses, that still has two plain letters in a row
  def untranslated_text
    texts = page.evaluate_script(<<~JS)
      (function () {
        var SKIPPED = 'script, style, template, textarea, noscript, code, pre, .ck, [translate=no], relative-time'
        var texts = []
        var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT)
        while (walker.nextNode()) {
          // CKEditor's toolbar (.ck) is its own, built in English (ckeditor/); translate="no" marks what isn't words, like
          // the environment's name; relative-time writes its text and title in the page's language itself, with Intl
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
    texts.map { |text| text.gsub(/\s+/, ' ').strip }.uniq.reject do |text|
      rest = data.reduce(text) { |left, value| left.include?(value) ? left.gsub(value, ' ') : left }
      !rest.gsub(%r{\S+@\S+|\S*://\S*|/\S+|#\h{3,8}\b|%recipient\.\w+%}, ' ').gsub(ENGLISH_FORMATS, ' ').gsub(CODES, ' ').match?(/[A-Za-z]{2}/)
    end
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
      public_paths = ['/', '/events', "/e/#{@event.slug}", "/o/#{@organisation.slug}", "/g/#{@gathering.slug}", '/accounts/new', '/accounts/sign_in']
      untranslated = untranslated_on(public_paths)
      account.set(locale: PSEUDO)
      sign_in(account)
      untranslated += untranslated_on(public_paths.first(5) + ['/accounts/edit', '/accounts/subscriptions', '/events/new', '/organisations/new'])
      assert_empty untranslated, untranslated.join("\n")
    end
  end
end
