module RuboCop
  module Cop
    module Dandelion
      # Don't rescue every error just to return a fixed value or nothing: a typo's NoMethodError then looks like the
      # failure you expected, and nobody hears of it. Rescue the errors you expect, or report it with
      # `ErrorReporting.capture_exception(e)`.
      #
      # @example
      #   # bad
      #   begin
      #     JSON.parse(body)
      #   rescue StandardError
      #     {}
      #   end
      #
      #   # bad
      #   response = client.get(path) rescue nil
      #
      #   # bad
      #   begin
      #     notify
      #   rescue StandardError
      #   end
      #
      #   # good
      #   begin
      #     JSON.parse(body)
      #   rescue JSON::ParserError
      #     {}
      #   end
      #
      #   # good
      #   begin
      #     client.get(path)
      #   rescue StandardError => e
      #     ErrorReporting.capture_exception(e)
      #     nil
      #   end
      class SwallowedError < Base
        MSG = 'Rescue the errors you expect here, or report it with `ErrorReporting.capture_exception(e)`: rescuing ' \
              'every error into a fixed value hides bugs.'
        BROAD = %i[StandardError Exception].freeze

        def on_resbody(node)
          return unless broad?(node)
          return unless node.body.nil? || fixed_value?(node.body)

          add_offense(node.loc.keyword)
        end

        private

        # A bare rescue (which catches StandardError), or one naming StandardError or Exception
        def broad?(node)
          node.exceptions.empty? || node.exceptions.any? { |exception| exception.const_type? && BROAD.include?(exception.short_name) }
        end

        # A literal, or return or next with one (or none)
        def fixed_value?(body)
          body = body.children.first if body.type?(:return, :next) && body.children.size <= 1
          body.nil? || body.recursive_basic_literal?
        end
      end
    end
  end
end
