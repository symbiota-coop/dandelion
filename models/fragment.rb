class Fragment
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  belongs_to_without_parent_validation :event, optional: true

  field :key, type: String
  field :value, type: String
  field :expires, type: Time

  validates_presence_of :key, :value, :expires
  validates_uniqueness_of :key

  # A cached partial is in one language, so each language has its own key; English keeps the key as given
  def self.localized_key(key, locale = I18n.locale)
    locale.to_s == I18n.default_locale.to_s ? key : "#{key}@#{locale}"
  end

  # The fragments for key in every language
  def self.in_every_locale(key)
    self.and(:key.in => Translation::LOCALES.keys.map { |locale| localized_key(key, locale) })
  end
end
