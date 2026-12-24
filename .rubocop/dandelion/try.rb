module RuboCop
  module Cop
    module Dandelion
      # Call a method on what may be nil with `&.`, not `.try`. `try` also answers nil when the object has no such method,
      # so a typo or a renamed method looks like a missing value rather than raising. Where records of several kinds are
      # passed and only some have the method, ask with `respond_to?`, or disable the cop, saying so.
      #
      # @example
      #   # bad
      #   ticket.ticket_type.try(:name)
      #   event_star.try(:destroy)
      #   record.try(field)
      #
      #   # good
      #   ticket.ticket_type&.name
      #   event_star&.destroy
      #   record.public_send(field) if record.respond_to?(field)
      class Try < Base
        extend AutoCorrector

        MSG = 'Use `&.`, not `.%<method>s`, which hides a method that does not exist.'
        RESTRICT_ON_SEND = %i[try try!].freeze

        def on_send(node)
          return unless node.arguments? || node.block_literal?

          add_offense(node.loc.selector, message: format(MSG, method: node.method_name)) do |corrector|
            name, *rest = node.arguments
            next unless node.receiver && name&.sym_type? && name.value.match?(/\A[a-z_]\w*[?!]?\z/)

            arguments = "(#{rest.map(&:source).join(', ')})" if rest.any?
            corrector.replace(node.receiver.source_range.end.join(node.source_range.end), "&.#{name.value}#{arguments}")
          end
        end
        alias on_csend on_send
      end
    end
  end
end
