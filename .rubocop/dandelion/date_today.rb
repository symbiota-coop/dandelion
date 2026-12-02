module RuboCop
  module Cop
    module Dandelion
      # `Date.today` (and `DateTime.now`, `Time.now.to_date`) is the server's date, which is UTC's, not the viewer's.
      # Mongoid queries a Date against a time field as midnight in `Time.zone`, which is the viewer's in a request, so
      # `Event.future(Date.today)` in Sydney before 11 a.m. listed yesterday's events. Say which date you mean:
      # `Time.zone.today` for the viewer's (the app's default zone outside a request), or `Time.now.utc.to_date` where
      # it's UTC's, like Stripe's days, the admin stats' months or `Daily.today`.
      #
      # @example
      #   # bad
      #   Event.future(Date.today)
      #   DateTime.now
      #   Time.now.to_date
      #
      #   # good
      #   Event.future(Time.zone.today)
      #   Stripe::Charge.list(created: { lt: Time.now.utc.to_date.to_time(:utc).to_i })
      class DateToday < Base
        MSG = '`%<code>s` is the server\'s (UTC) date: use `Time.zone.today` for the viewer\'s, or `Time.now.utc.to_date` where UTC is meant.'
        RESTRICT_ON_SEND = %i[today now to_date].freeze

        def_node_matcher :server_date?, <<~PATTERN
          {
            (send (const {nil? cbase} :Date) :today)
            (send (const {nil? cbase} :DateTime) :now)
            (send (send (const {nil? cbase} :Time) :now) :to_date)
          }
        PATTERN

        def on_send(node)
          return unless server_date?(node)

          add_offense(node, message: format(MSG, code: node.source))
        end
      end
    end
  end
end
