module RuboCop
  module Cop
    module Dandelion
      # An event's and an organisation's URLs come from `Event#path` and `Organisation#path` (`/e/<slug>`, `/o/<slug>`),
      # and their full URLs, for emails, feeds and anything read off the site, from `#url`, so that changing a URL means
      # changing one method rather than finding every copy. Build the rest of a URL on them: `"#{event.path}/edit"`.
      # Tests keep their literal paths, as they check what the URLs are.
      #
      # @example
      #   # bad
      #   redirect "/e/#{@event.slug}"
      #   link_to organisation.name, "/o/#{organisation.slug}/edit"
      #   "#{ENV['BASE_URI']}/e/#{event.slug}"
      #
      #   # good
      #   redirect @event.path
      #   link_to organisation.name, "#{organisation.path}/edit"
      #   event.url
      #   "/e/#{params[:slug]}"
      class HandBuiltPath < Base
        MSG = 'Use `%<receiver>s.%<method>s` rather than building its URL by hand.'

        def_node_matcher :slug_of, '(begin (send $!nil? :slug))'
        def_node_matcher :base_uri?, "(begin (send (const {nil? cbase} :ENV) :[] (str \"BASE_URI\")))"

        def on_dstr(node)
          node.children.each_cons(2).with_index do |(str, interpolation), i|
            next unless str.str_type? && str.value.match?(%r{/[eo]/\z})

            receiver = slug_of(interpolation)
            next unless receiver

            full = str.value.match?(%r{\A/[eo]/\z}) && i.positive? && base_uri?(node.children[i - 1])
            add_offense(interpolation, message: format(MSG, receiver: receiver.source, method: full ? 'url' : 'path'))
          end
        end
      end
    end
  end
end
