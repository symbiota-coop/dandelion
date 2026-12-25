module RuboCop
  module Cop
    module Dandelion
      # Templates don't build Mongo queries: a query goes in a model scope or method (code about a model) or a helper
      # (code only views call), so templates only render what they're given, and the query can be tested and reused.
      #
      # Flagged, when called on something with arguments: the calls that build a query's selector or projection, `and`,
      # `where`, `or`, `any_of`, `nor`, `aggregate`, `pluck`, `only`, `distinct` and `order_by`. None of these is a method
      # of Ruby's own arrays and hashes, so plain Ruby isn't flagged. Allowed: scopes, associations and methods a model or
      # helper defines (`account.facilitated_events`, `events.live.future`), with `count`, `exists?`, `first` and `each` on
      # what they return; sorting what's given with `order('name asc')` and paging it with `paginate(page: params[:page])`;
      # finding the viewer's own record with `find_by(account: current_account)`; and Ruby's own `sort_by`, `select`, `map`
      # and the like. Called with no arguments these names can be fields, so aren't flagged.
      #
      # @example
      #   # bad
      #   Event.and(:id.in => account.event_facilitations.pluck(:event_id)).exists?
      #   @organisation.activities.order('name asc').pluck(:name, :id)
      #   @organisation.carousels.and(button: true).order('o asc')
      #
      #   # good
      #   account.facilitated_events.exists?
      #   @events.paginate(page: params[:page], per_page: 20)
      #   @organisation.carousels.buttons
      #   @organisation.carousels.order('o asc')
      #   organisation.organisationships.find_by(account: current_account)
      class ViewQuery < Base
        MSG = "Templates don't build queries: move `%<method>s` into a model scope or method, or a helper, and call that."
        RESTRICT_ON_SEND = %i[and where or any_of nor aggregate pluck only distinct order_by].freeze

        def on_send(node)
          return unless node.receiver && node.arguments?

          add_offense(node.loc.selector, message: format(MSG, method: node.method_name))
        end
        alias on_csend on_send
      end
    end
  end
end
