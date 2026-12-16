Dandelion::App.helpers do
  # UI text, from app/locale (lib/translation.rb). Overrides Padrino's t
  def t(key, **options)
    Translation.t(key, **options)
  end
end
