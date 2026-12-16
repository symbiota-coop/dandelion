# UI text, from app/locale (AGENTS.md, Translation): the t that templates, controllers and helpers call, and email
# templates too (EmailHelper::TemplateContext). It differs from I18n.t in two ways:
# - a key missing from app/locale raises outside production, so a mistyped key fails tests; in production the error
#   goes to Sentry and the page shows the key's last part, humanised, rather than failing
# - as in Rails, a key ending _html returns HTML: values put into it are escaped unless they're html_safe (a link_to,
#   say), and the result is html_safe. Any other key's text is escaped by <%= %> like any string, so keep HTML out of it
module Translation
  # The languages people can read the UI in, by their own names. app/locale has a folder for each, kept in step with
  # en (test_translations_complete). A page is in the signed in account's language, or the one they picked with the
  # switcher (session), or else the first their browser asks for (Accept-Language), or else English (set_locale)
  LOCALES = { 'en' => 'English', 'de' => 'Deutsch', 'es' => 'Español', 'fr' => 'Français', 'pt-PT' => 'Português', 'sv' => 'Svenska' }.freeze

  # The languages Stripe Checkout's page can be shown in (its `locale`, https://docs.stripe.com/api/checkout/sessions/create)
  STRIPE_CHECKOUT_LOCALES = %w[bg cs da de el en en-GB es es-419 et fi fil fr fr-CA hr hu id it ja ko lt lv ms mt nb nl pl pt pt-BR ro ru sk sl sv th tr vi zh zh-HK zh-TW].freeze

  def self.locale?(locale)
    LOCALES.key?(locale.to_s)
  end

  # Stripe Checkout's code for locale, so its payment page is in the language the buyer was reading: Stripe calls
  # European Portuguese pt, and Brazilian pt-BR. A language Stripe hasn't got leaves it to the browser's (auto)
  def self.stripe_checkout_locale(locale = I18n.locale)
    locale = locale.to_s
    return locale if STRIPE_CHECKOUT_LOCALES.include?(locale)

    language = locale.split('-').first
    STRIPE_CHECKOUT_LOCALES.include?(language) ? language : 'auto'
  end

  # The locale a language tag (pt-BR, en-GB, pt) is read in, if any
  def self.locale_for_tag(tag)
    tag = tag.to_s.strip.downcase
    return if tag.empty?

    LOCALES.keys.find { |locale| locale.downcase == tag } || LOCALES.keys.find { |locale| locale.split('-').first.downcase == tag.split('-').first }
  end

  # The first locale an Accept-Language header asks for, by quality
  def self.locale_for_accept_language(header)
    tags = header.to_s.split(',').filter_map.with_index do |part, index|
      tag, *params = part.split(';')
      quality = params.find { |param| param.strip.start_with?('q=') }&.strip&.delete_prefix('q=')&.to_f || 1.0
      [tag, -quality, index] if quality.positive?
    end
    tags.sort_by { |_, quality, index| [quality, index] }.each do |tag, _, _|
      locale = locale_for_tag(tag)
      return locale if locale
    end
    nil
  end

  def self.t(key, **options)
    html = key.to_s.end_with?('_html')
    if html
      options = options.to_h do |name, value|
        [name, I18n::RESERVED_KEYS.include?(name) || !value.is_a?(String) ? value : ERB::Util.html_escape(value)]
      end
    end
    text = I18n.t(key, **options, raise: true)
    html ? text.html_safe : text
  rescue I18n::MissingTranslationData, I18n::MissingInterpolationArgument => e
    raise unless Padrino.env == :production

    ErrorReporting.capture_exception(e)
    key.to_s.split('.').last.delete_suffix('_html').humanize
  end
end
