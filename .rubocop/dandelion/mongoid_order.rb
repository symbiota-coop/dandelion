module RuboCop
  module Cop
    module Dandelion
      # Sort with `.order('created_at desc')`, a string of fields and directions, not `.order_by` nor a hash or
      # `:created_at.desc`, so each sort is written one way.
      #
      # @example
      #   # bad
      #   events.order_by(start_time: 1)
      #   orders.order(completed_at: :desc, created_at: :desc)
      #   comments.order(:created_at.desc)
      #
      #   # good
      #   events.order('start_time asc')
      #   orders.order('completed_at desc, created_at desc')
      class MongoidOrder < Base
        MSG = "Sort with `.order('field asc')` (or `desc`), a string."
        RESTRICT_ON_SEND = %i[order order_by].freeze

        def on_send(node)
          return unless node.receiver && node.arguments?

          add_offense(node.loc.selector) if node.method?(:order_by) || node.arguments.any? { |argument| argument.hash_type? || direction?(argument) }
        end
        alias on_csend on_send

        private

        def direction?(argument)
          argument.send_type? && %i[asc desc].include?(argument.method_name) && argument.receiver&.sym_type?
        end
      end
    end
  end
end
