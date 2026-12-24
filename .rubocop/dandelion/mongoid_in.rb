module RuboCop
  module Cop
    module Dandelion
      # Use `.and(:field.in => [...])` and `.and(:field.nin => [...])`, not Mongoid's `.in` and `.not_in` (or their aliases), so each is written one way.
      #
      # @example
      #   # bad
      #   Account.in(id: ids)
      #   accounts.not_in(id: ids)
      #
      #   # good
      #   Account.and(:id.in => ids)
      #   accounts.and(:id.nin => ids)
      class MongoidIn < Base
        MSG = 'Use `.and(:field.%<operator>s => [...])`, not `.%<method>s(field: [...])`.'
        OPERATORS = { in: :in, any_in: :in, not_in: :nin, nin: :nin }.freeze
        RESTRICT_ON_SEND = OPERATORS.keys.freeze

        def on_send(node)
          # Only with a hash, as Mongoid's take: another library's `in` may take something else
          return unless node.first_argument&.hash_type?

          add_offense(node.loc.selector, message: format(MSG, operator: OPERATORS[node.method_name], method: node.method_name))
        end
        alias on_csend on_send
      end
    end
  end
end
