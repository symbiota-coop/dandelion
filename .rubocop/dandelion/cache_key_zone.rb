module RuboCop
  module Cop
    module Dandelion
      # A `cp` key with the viewer's zone in it keeps a copy of the fragment for each zone its viewers are in: event
      # cards and the home page's trending events did, hundreds of copies of each. Keep what's cached the same in every
      # zone (erb_lint's CachedViewerZone checks the partials): show times with `local_time_tag`, which the browser
      # rewrites in the viewer's zone, and work out dates in UTC (`Time.now.utc.beginning_of_day`) or the event's zone.
      #
      # @example
      #   # bad
      #   cp(:'events/trending', key: "/events/trending?timezone=#{current_account.time_zone}")
      #   cp(:'events/block', key: "/e/#{event.slug}&tz=#{session[:time_zone]}")
      #
      #   # good
      #   cp(:'events/trending', key: '/events/trending')
      #   cp(:'events/block', key: event_block_cache_key(event))
      class CacheKeyZone < Base
        MSG = 'A `cp` key with the zone in it caches a copy for each zone: keep the fragment the same in every zone ' \
              '(`local_time_tag` for times, UTC or the event\'s zone for dates) and leave the zone out of the key.'
        RESTRICT_ON_SEND = %i[cp].freeze

        def_node_matcher :cp_key, <<~PATTERN
          (send nil? :cp ... (hash <(pair (sym :key) $_) ...>))
        PATTERN

        def on_send(node)
          key = cp_key(node)
          return unless key&.source&.match?(/time_?zone/i)

          add_offense(key)
        end
      end
    end
  end
end
