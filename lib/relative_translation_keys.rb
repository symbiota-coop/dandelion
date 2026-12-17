# Relative keys in templates (AGENTS.md, Translation): t('.title') in app/views/events/show.erb is
# t('events.show.title'), in the partial events/_ticket_type.erb t('events._ticket_type.title'), and in contact.erb,
# directly in app/views, t('root.contact.title'). The key is written out when the template compiles, from the file
# it's in, so it costs nothing at runtime and is the same whichever template renders a partial.
# test_translation_keys_exist and script/i18n_verify expand keys the same way.
module RelativeTranslationKeys
  VIEWS = File.expand_path('../app/views', __dir__)
  # t('. or t(". in Ruby code, not some_t( or .t(
  CALL = /(?<![\w.@$:])t\(\s*(['"])\./
  RUBY = /<%.*?%>/m

  # events.show for app/views/events/show.erb, root.contact for app/views/contact.erb
  def self.prefix(path)
    relative = File.expand_path(path).delete_prefix("#{VIEWS}/").delete_suffix('.erb')
    relative.include?('/') ? relative.tr('/', '.') : "root.#{relative}"
  end

  # The template with each relative key in its Ruby written out in full
  def self.expand(source, path)
    return source unless path && File.expand_path(path).start_with?("#{VIEWS}/") && source.include?('.')

    prefix = prefix(path)
    source.gsub(RUBY) { |code| code.gsub(CALL) { "t(#{Regexp.last_match(1)}#{prefix}." } }
  end

  # Padrino's templates (Tilt), before Erubi compiles them
  module Template
    def prepare
      @data = RelativeTranslationKeys.expand(@data, file)
      super
    end
  end
end

Padrino::Rendering::ErubiTemplate.prepend(RelativeTranslationKeys::Template) if defined?(Padrino::Rendering::ErubiTemplate)
