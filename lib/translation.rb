# UI text, from app/locale (AGENTS.md, Translation): the t that templates, controllers and helpers call, and email
# templates too (EmailHelper::TemplateContext). It differs from I18n.t in two ways:
# - a key missing from app/locale raises outside production, so a mistyped key fails tests; in production the error
#   goes to Sentry and the page shows the key's last part, humanised, rather than failing
# - as in Rails, a key ending _html returns HTML: values put into it are escaped unless they're html_safe (a link_to,
#   say), and the result is html_safe. Any other key's text is escaped by <%= %> like any string, so keep HTML out of it
module Translation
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
