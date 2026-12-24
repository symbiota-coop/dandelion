module RuboCop
  module Cop
    module Dandelion
      # Name the template given to `partial`, `cp` and `erb` with a symbol, as almost all of them are, not a string.
      #
      # @example
      #   # bad
      #   partial 'accounts/search_result', locals: { account: account }
      #   erb 'events/show'
      #   partial "membership_row/#{column}"
      #
      #   # good
      #   partial :'accounts/search_result', locals: { account: account }
      #   erb :'events/show'
      #   partial :"membership_row/#{column}"
      class PartialSymbol < Base
        extend AutoCorrector

        MSG = "Name the template with a symbol: `%<method>s :'folder/name'`."
        RESTRICT_ON_SEND = %i[partial cp erb].freeze

        def on_send(node)
          template = node.first_argument
          return unless node.receiver.nil? && (template&.str_type? || template&.dstr_type?)

          add_offense(template, message: format(MSG, method: node.method_name)) do |corrector|
            corrector.insert_before(template, ':') if template.source.start_with?("'", '"')
          end
        end
      end
    end
  end
end
