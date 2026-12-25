module RuboCop
  module Cop
    module Dandelion
      # Templates show people's rich text with `rich_text(html)` (`links: true` to link bare URLs, `iframes: true` for
      # event descriptions) and strip names and the like of tags with `strip_html(text)`, both in
      # `app/helpers/markup_helpers.rb`, rather than calling Sanitize themselves: each hand-written call is one more place
      # to pick the wrong config, forget the Rinku or wrap it wrongly. Emails use `EmailHelper.rich_text`.
      #
      # @example
      #   # bad
      #   Sanitize.fragment(Rinku.auto_link(account.bio), Sanitize::Config::DANDELION)
      #
      #   # good
      #   rich_text(account.bio, links: true)
      class RichText < Base
        MSG = 'Show rich text with `rich_text(html)` (`links: true`, `iframes: true`), or strip tags with `strip_html(text)`, ' \
              'not Sanitize directly.'

        def_node_matcher :sanitize?, '(const {nil? cbase} :Sanitize)'

        def on_const(node)
          add_offense(node) if sanitize?(node)
        end
      end
    end
  end
end
