require 'yaml'
require_relative 'translation'

# Reads app/locale, whose files hold every language's text together, under its key (AGENTS.md, Translation):
#
#   events:
#     show:
#       sold_out:
#         en: Sold out
#         de: Ausverkauft
#
# I18n's own files have the language at the top, so I18nBackend turns ours round as I18n loads them. The gems' files,
# elsewhere, load as they are
module LocaleFiles
  ROOT = File.expand_path('../app/locale', __dir__)

  class Error < StandardError; end

  def self.paths
    Dir[File.join(ROOT, '**/*.yml')]
  end

  # A file's text by language: { 'en' => { 'events' => { 'show' => { 'sold_out' => 'Sold out' } } }, 'de' => ... }
  def self.read(path)
    by_language(YAML.safe_load_file(path), path)
  end

  # Every file's text in a language, as one hash of full keys: { 'events.show.sold_out' => 'Sold out' }. A plural
  # (one:, other:) is one value
  def self.texts(locale)
    paths.each_with_object({}) { |path, all| flatten(read(path).fetch(locale, {}), nil, all) }
  end

  def self.plural?(value)
    value.is_a?(Hash) && value.key?('other') && (value.keys - %w[zero one two few many other]).empty?
  end

  # The keys' own type (strings, or symbols from I18n) is kept
  def self.by_language(data, path)
    raise Error, "#{path} must hold keys, each with its text in every language" unless data.is_a?(Hash)

    data.each_with_object({}) { |(key, value), languages| place(value, [key], languages, path) }
  end

  def self.place(value, keys, languages, path)
    raise Error, "#{path}: #{keys.join('.')} must have its text under each language (en:, de:...)" unless value.is_a?(Hash) && value.any?

    ours, others = value.keys.partition { |key| Translation.locale?(key) }
    if ours.empty?
      value.each { |key, inner| place(inner, keys + [key], languages, path) }
    elsif others.any?
      raise Error, "#{path}: #{keys.join('.')} has #{others.join(', ')} beside its languages"
    else
      value.each do |locale, text|
        parent = keys[0...-1].reduce(languages[locale] ||= {}) { |hash, key| hash[key] ||= {} }
        parent[keys.last] = text
      end
    end
  end
  private_class_method :place

  def self.flatten(hash, prefix, out)
    hash.each do |key, value|
      full = prefix ? "#{prefix}.#{key}" : key.to_s
      value.is_a?(Hash) && !plural?(value) ? flatten(value, full, out) : out[full] = value
    end
    out
  end
  private_class_method :flatten

  # Prepended to I18n's backend (config/boot.rb)
  module I18nBackend
    private

    def load_yml(filename)
      data, symbolized = super
      return [data, symbolized] unless File.expand_path(filename).start_with?("#{ROOT}/")

      [LocaleFiles.by_language(data, filename), symbolized]
    end
  end
end
