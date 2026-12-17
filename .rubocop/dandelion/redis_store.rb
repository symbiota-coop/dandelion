module RuboCop
  module Cop
    module Dandelion
      # Get a Redis cache store from `RedisCache.store(namespace)` (lib/redis_cache.rb), rather than making one: each
      # store opens its own connections, and one made in a route (`@cache ||= ...`) is made again for every request, as
      # each request has its own app instance.
      #
      # @example
      #   # bad
      #   @cache ||= ActiveSupport::Cache::RedisCacheStore.new(url: ENV['REDIS_URL'], namespace: 'search')
      #
      #   # good
      #   RedisCache.store('search')
      class RedisStore < Base
        MSG = "Use `RedisCache.store(namespace)` (lib/redis_cache.rb) rather than making a Redis cache store."
        RESTRICT_ON_SEND = %i[new].freeze

        def_node_matcher :redis_store_new?, '(send (const (const (const {nil? cbase} :ActiveSupport) :Cache) :RedisCacheStore) :new ...)'

        def on_send(node)
          return unless redis_store_new?(node)

          add_offense(node)
        end
      end
    end
  end
end
