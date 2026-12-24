module RuboCop
  module Cop
    module Dandelion
      # Never use Mongoid `.or`: it ORs against whatever is already in the selector, so `Event.live.or(featured: true)` means live or featured.
      # Nor `any_of`, which is correct but easily confused with it: `.and('$or' => [...])` is the one way we write an OR.
      #
      # @example
      #   # bad
      #   Event.live.or({ featured: true }, { boosted: true })
      #   Event.live.any_of({ featured: true }, { boosted: true })
      #
      #   # good
      #   Event.live.and('$or' => [{ featured: true }, { boosted: true }])
      class MongoidOr < Base
        MSG = "Don't use Mongoid `.or`, which ORs against the whole selector so far; use `.and('$or' => [...])`."
        ANY_OF_MSG = "Don't use Mongoid `any_of`, so we write ORs one way; use `.and('$or' => [...])`."
        RESTRICT_ON_SEND = %i[or any_of].freeze

        def on_send(node)
          # `any_of` needs no receiver in a model's class methods
          return add_offense(node.loc.selector, message: ANY_OF_MSG) if node.method?(:any_of)
          return unless node.receiver

          add_offense(node.loc.selector)
        end
        alias on_csend on_send
      end
    end
  end
end
