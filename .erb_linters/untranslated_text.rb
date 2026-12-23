# frozen_string_literal: true

require 'erb_lint/linters/hard_coded_string'

module ERBLint
  module Linters
    # UI text comes from app/locale (AGENTS.md, Translation), so the app can be translated: text between tags, as
    # erb_lint's HardCodedString finds it (not in <script> or <style>), and the attributes people read or hear. Areas not
    # yet moved to app/locale are excluded in .erb_lint.yml, and an area comes off that list once it's done
    class UntranslatedText < HardCodedString
      include LinterRegistry

      MESSAGE = 'UntranslatedText: Move this text to app/locale, in every language, and show it with `t(...)` (AGENTS.md, Translation): %s'

      # Attributes whose text people read or hear
      ATTRIBUTES = %w[placeholder title alt aria-label data-confirm data-bs-title].freeze
      # An attribute with literal text in its value (ERB blanked out first): at least two letters in a row
      ATTRIBUTE = /\s(#{ATTRIBUTES.map { |a| Regexp.escape(a) }.join('|')})=(["'])([^"']*?[[:alpha:]]{2}[^"']*?)\2/o

      def run(processed_source)
        super
        source = processed_source.file_content.gsub(/<%.*?%>/m) { |erb| ' ' * erb.length }
        source.scan(ATTRIBUTE) do
          match = Regexp.last_match
          add_offense(processed_source.to_source_range(match.begin(3)...match.end(3)), format(MESSAGE, match[3].strip))
        end
      end

      private

      # Only text with two letters in a row in it, once entities and words with a Mailgun %recipient.x% variable in them
      # (/confirm_email/%recipient.token%) are out: punctuation, symbols and numbers stay as they are. Email templates
      # write variables as bare text, as <%= %> outputs strings through EmailHelper.untrusted, which disables them
      def check_string?(str)
        str.gsub(/&#?\w+;|\S*%recipient\.\w+%\S*/, '').match?(/[[:alpha:]]{2}/)
      end

      def message(string)
        format(MESSAGE, string.strip)
      end
    end
  end
end
