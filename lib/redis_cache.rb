# The Redis cache stores (REDIS_URL) that short-lived counters and caches live in (AGENTS.md, Mongo): one per namespace
# for the whole process, as each store opens its own connections. Tests have no Redis, so the stores they rely on are
# replaced with MemoryStores (test/setup/outside_services.rb)
module RedisCache
  STORES = Concurrent::Map.new

  def self.store(namespace = nil)
    STORES.compute_if_absent(namespace) { ActiveSupport::Cache::RedisCacheStore.new(url: ENV['REDIS_URL'], namespace: namespace) } # rubocop:disable Dandelion/RedisStore -- this is RedisCache.store, which the cop points to
  end
end
