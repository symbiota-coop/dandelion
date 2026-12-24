module RuboCop
  module Cop
    module Dandelion
      # UI text comes from app/locale (AGENTS.md, Translation), so every language gets it. erb_lint's UntranslatedText
      # finds text in a template's HTML, but not in its Ruby, nor in controllers, helpers and models: a link's text, a
      # flash message, a form's placeholder, hint or button, a confirm prompt, or a validation message (which forms
      # show). Text with two letters in a row is text people read; show it with `t(...)` (`I18n.t` outside views). And
      # strftime's month and day names (%b, %B, %a, %A) are always English, where I18n.l gives the page's language's
      #
      # @example
      #   # bad
      #   link_to 'Delete', path
      #   flash[:notice] = 'Saved'
      #   f.submit_block button_text: 'Save'
      #   errors.add(:email, 'is taken')
      #   event.start_time.strftime('%b')
      #
      #   # good
      #   link_to t('events.show.delete'), path
      #   flash[:notice] = t('controllers.events.saved')
      #   f.submit_block button_text: t('events.edit.save')
      #   errors.add(:email, I18n.t('models.account.email_taken'))
      #   link_to '&times;'.html_safe, path
      #   link_to event.name, path
      #   flash[:notice] = "<strong>#{t('controllers.accounts.awesome')}</strong>"
      #   I18n.l(event.start_time, format: '%b')
      #   event.start_time.strftime('%Y-%m-%d')
      class UntranslatedString < Base
        MSG = 'Move this text to app/locale, in every language, and show it with `t(...)` (`I18n.t` outside views) (AGENTS.md, Translation).'
        NAMES_MSG = "strftime's month and day names are English: use `I18n.l(time, format: '...')` (AGENTS.md, Translation)."

        # Options whose text people read or hear
        TEXT_OPTIONS = %i[notice button_text placeholder hint confirm title alt aria_label].freeze

        def on_send(node)
          if node.method?(:link_to) || node.method?(:button_to)
            check(node.first_argument)
          elsif node.method?(:[]=) && flash?(node.receiver)
            check(node.last_argument)
          elsif node.method?(:add) && node.receiver&.send_type? && node.receiver.method?(:errors)
            check(node.arguments[1])
          elsif node.method?(:strftime) && node.first_argument&.str_type? && node.first_argument.value.match?(/%[-_0^#]?[aAbB]/)
            add_offense(node, message: NAMES_MSG)
          end
          node.arguments.select(&:hash_type?).each { |hash| check_options(hash) }
        end
        alias on_csend on_send

        private

        def flash?(node)
          node&.send_type? && (node.method?(:flash) || (node.method?(:now) && flash?(node.receiver)))
        end

        def check_options(hash)
          hash.pairs.each do |pair|
            key = pair.key.value if pair.key.sym_type? || pair.key.str_type?
            next unless key

            if pair.value.hash_type? && %i[data aria].include?(key.to_sym)
              check_options(pair.value)
            elsif TEXT_OPTIONS.include?(key.to_s.tr('-', '_').to_sym)
              check(pair.value)
            end
          end
        end

        def check(node)
          return unless node && %i[str dstr].include?(node.type)

          # The literal parts, with each interpolation a gap, and HTML tags (around translated text) out
          text = node.str_type? ? node.value : node.children.map { |part| part.str_type? ? part.value : "\0" }.join
          add_offense(node) if text.gsub(/<[^>]*>/, '').match?(/[[:alpha:]]{2}/)
        end
      end
    end
  end
end
