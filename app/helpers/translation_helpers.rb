Dandelion::App.helpers do
  # UI text, from app/locale (lib/translation.rb). Overrides Padrino's t
  def t(key, **options)
    Translation.t(key, **options)
  end

  # The page's language (Translation::LOCALES says how it's chosen)
  def set_locale
    I18n.locale = [current_account&.locale, session[:locale]].find { |locale| Translation.locale?(locale) } ||
                  Translation.locale_for_accept_language(request.env['HTTP_ACCEPT_LANGUAGE']) ||
                  I18n.default_locale
  end
end
