# Helpers the tests that look for untranslated text share (test/translations/untranslated_pages_test.rb,
# test/messages/email_templates_test.rb): a pseudo-language made from English, each letter of each translation swapped
# for an accented one ("Sávé"), so text left in plain letters came from somewhere other than app/locale: a template, a
# helper or a script. Names and other data the records hold are plain too, so they're taken out first
module PseudoLanguageHelpers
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
    'YouTube', 'Spotify', 'Substack', 'Instagram', 'GitHub', # where we are, on the contact page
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

  # Mailgun's %recipient.x%, which the records' text and the emails' both have as ¤, so neither the data nor the
  # variable's name counts as untranslated
  VARIABLE = /%recipient\.\w+%/

  def self.accent(value)
    case value
    when String then value.gsub(/(#{NOT_TEXT})|[A-Za-z]/o) { Regexp.last_match(1) || ACCENTED[Regexp.last_match(0)] }
    when Hash then value.transform_values { |each| accent(each) }
    when Array then value.map { |each| accent(each) }
    else value
    end
  end

  # The pseudo-language is one of ours while the block runs: I18n has it, and so do set_locale, POST /locale and
  # Mailer.deliver
  def in_pseudo_language(&)
    I18n.backend.send(:init_translations) unless I18n.backend.initialized?
    available_locales = I18n.available_locales
    # First, as I18n stores no translations for a language it doesn't have
    I18n.available_locales += [PSEUDO.to_sym]
    I18n.backend.store_translations(PSEUDO, PseudoLanguageHelpers.accent(I18n.backend.send(:translations)[:en]))
    locale = Translation.method(:locale?)
    Translation.stub(:locale?, ->(value) { value.to_s == PSEUDO || locale.call(value) }, &)
  ensure
    I18n.available_locales = available_locales
  end

  # Every string the records hold, longest first: names, descriptions, emails, codes and the like
  def data
    @data ||= Mongoid.default_client.collections.flat_map { |collection| collection.find.flat_map { |document| strings_in(document) } }
                     .push(*SAME_IN_EVERY_LANGUAGE).uniq.select { |text| text.match?(/[A-Za-z]{2}/) }.sort_by { |text| -text.length }
  end

  # A string, each of its lines, the text between its HTML tags and bracketed tags, and what's in the brackets
  # ([gathering_name], a checkbox question's [Photos OK?]), as an email or page shows it
  def strings_in(value)
    case value
    when String
      value = value.gsub(VARIABLE, '¤')
      [value, *value.split(/\s*\n\s*/), *value.split(/<[^<>]*>|\[[^\]]*\]|\n/), *value.scan(/\[([^\]]*)\]/).flatten].map(&:strip)
    when Hash, BSON::Document then value.values.flat_map { |each| strings_in(each) }
    when Array then value.flat_map { |each| strings_in(each) }
    else []
    end
  end

  # Those of texts that still have two plain letters in a row once the records' data, URLs, email addresses, English's
  # formats and codes are out
  def untranslated(texts)
    texts.map { |text| text.gsub(/\s+/, ' ').strip }.uniq.reject do |text|
      rest = data.reduce(text.gsub(VARIABLE, '¤')) { |left, value| left.include?(value) ? left.gsub(value, ' ') : left }
      !rest.gsub(%r{\S+@\S+|\S*://\S*|/\S+|#\h{3,8}\b}, ' ').gsub(ENGLISH_FORMATS, ' ').gsub(CODES, ' ').match?(/[A-Za-z]{2}/)
    end
  end
end
