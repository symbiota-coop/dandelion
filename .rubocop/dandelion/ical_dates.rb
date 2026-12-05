module RuboCop
  module Cop
    module Dandelion
      # Code that builds iCal (any method that names `Icalendar`) gives a time field's date in `Time.zone` if it calls
      # `start_time.to_date` or `end_time.to_date`: the viewer's in a request, the app's default in a job. The feeds are
      # cached for whoever fetches them next, and the attachments sent to everyone, so whether an event lasted one day,
      # and the date of its all-day entry, came out differently. Use `own_zone_dates` (WhenDetails), in the event's zone.
      #
      # @example
      #   # bad
      #   def ical
      #     same_day = start_time.to_date == end_time.to_date
      #     cal = Icalendar::Calendar.new
      #     cal.event { |e| e.dtstart = Icalendar::Values::Date.new(event.start_time.to_date) }
      #   end
      #
      #   # good
      #   def ical
      #     start_date, end_date = own_zone_dates
      #     cal = Icalendar::Calendar.new
      #     cal.event { |e| e.dtstart = Icalendar::Values::Date.new(start_date) }
      #   end
      #   def summary
      #     start_time.to_date
      #   end
      class IcalDates < Base
        MSG = '`%<code>s` is the date in `Time.zone` (the viewer\'s, or the default in a job), so iCal would differ by who ' \
              'fetched it: use `own_zone_dates`, the dates in the event\'s own zone.'
        RESTRICT_ON_SEND = %i[to_date].freeze

        def_node_matcher :time_field_date?, <<~PATTERN
          (send (send _ {:start_time :end_time}) :to_date)
        PATTERN

        def_node_search :names_icalendar?, <<~PATTERN
          (const {nil? cbase} :Icalendar)
        PATTERN

        def on_send(node)
          return unless time_field_date?(node)

          method = node.each_ancestor(:def, :defs).first
          return unless method && names_icalendar?(method)

          add_offense(node, message: format(MSG, code: node.source))
        end
      end
    end
  end
end
