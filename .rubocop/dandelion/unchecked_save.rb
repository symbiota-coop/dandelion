module RuboCop
  module Cop
    module Dandelion
      # `save`, `create` and `update_attributes` return false (or an unsaved record) when a validation fails, so a route that
      # ignores what they return tells someone their change was saved when it wasn't, and goes on to send its emails. Say what
      # went wrong: `halt 422` with the errors for a pagelet's form (pagelets.js shows them by its field), or a flash message
      # or the form again for a page. Where nothing someone enters can make it fail, use `save!`, `create!` or
      # `update_attributes!`, so a failure is reported. Where a failure is fine (starring what's already starred), disable
      # the cop, saying why.
      #
      # @example
      #   # bad
      #   @ticket.save
      #   200
      #
      #   Role.create(name: params[:name], rota: @rota)
      #   redirect back
      #
      #   # good
      #   halt 422, @ticket.errors.full_messages.to_sentence unless @ticket.save
      #   account.sign_ins.create!(request: request)
      #   flash[:error] = @photo.errors.full_messages.to_sentence unless @photo.save
      class UncheckedSave < Base
        MSG = 'Check what `%<method>s` returns and say what went wrong, or use `%<method>s!`.'
        RESTRICT_ON_SEND = %i[save create update_attributes].freeze

        def on_send(node)
          return if !node.receiver || used?(node)

          add_offense(node.loc.selector, message: format(MSG, method: node.method_name))
        end
        alias on_csend on_send

        private

        # Whether anything reads the value: not when another statement follows it, in its own body or that of the if, case
        # or begin it ends. The last statement of a method or block is what it returns, so counts as read
        def used?(node)
          parent = node.parent
          case parent&.type
          when :begin, :kwbegin then node.equal?(parent.children.last) && used?(parent)
          when :if, :case then node.equal?(parent.children.first) || used?(parent)
          when :when then !node.equal?(parent.body) || used?(parent)
          when :rescue, :resbody, :ensure then used?(parent)
          else true
          end
        end
      end
    end
  end
end
