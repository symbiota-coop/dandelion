module RuboCop
  module Cop
    module Dandelion
      # The gathering checks in access_control.rb look the viewer's membership up and set @membership, so a route that
      # calls one needn't look it up again, which is a second query for the same record. A route without one (the
      # gathering's page, joining, applying) looks it up itself.
      #
      # @example
      #   # bad
      #   get '/g/:slug/rotas' do
      #     @gathering = gathering_from_params
      #     @membership = @gathering.memberships.find_by(account: current_account)
      #     membership_required!
      #     erb :'rotas/rotas'
      #   end
      #
      #   # good
      #   get '/g/:slug/rotas' do
      #     @gathering = gathering_from_params
      #     membership_required!
      #     erb :'rotas/rotas'
      #   end
      #   get '/g/:slug/join' do
      #     @gathering = gathering_from_params
      #     @membership = @gathering.memberships.find_by(account: current_account)
      #     erb :'gatherings/join'
      #   end
      class RedundantMembershipLookup < Base
        MSG = '`%<check>s` sets @membership, so this looks it up twice: leave this line out, and use @membership after the check.'.freeze
        VERBS = %i[get post put patch delete].to_set.freeze

        def_node_matcher :route_body, '(block (send nil? %VERBS (str _) ...) _ $_)'
        # membership_required! sets it only for the viewer and @gathering, its defaults, not another account or gathering
        def_node_search :checks, <<~PATTERN
          {
            (send nil? ${:gathering_admins_only! :own_or_gathering_admins_only!} ...)
            (send nil? $:membership_required! (ivar :@gathering) ? (hash ...) ?)
          }
        PATTERN
        def_node_search :lookups, <<~PATTERN
          {
            (ivasgn :@membership #viewers_membership?)
            (or_asgn (ivasgn :@membership) #viewers_membership?)
          }
        PATTERN
        def_node_matcher :viewers_membership?, <<~PATTERN
          (call (call (ivar :@gathering) :memberships) :find_by (hash (pair (sym :account) (send nil? :current_account))))
        PATTERN

        def on_block(node)
          body = route_body(node)
          return unless body

          check = checks(body).first
          return unless check

          lookups(body).each { |lookup| add_offense(lookup, message: format(MSG, check: check)) }
        end
      end
    end
  end
end
