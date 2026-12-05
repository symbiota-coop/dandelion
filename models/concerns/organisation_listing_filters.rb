# What an organisation's events listing offers to filter by: the tags and local groups of its live public upcoming
# events, its own and those it cohosts (local groups only its own). They're the same whatever the listing's filters,
# and working them out took most of each listing page (~450 ms of 600 for The Psychedelic Society, December 2026), so
# crawlers sending every combination of filters made the same work over and over. So they're kept for a few minutes
# per organisation, in Redis with the app's other short-lived caches: a tag or local group given to an event shows
# within LISTING_FILTERS_TTL
module OrganisationListingFilters
  extend ActiveSupport::Concern

  LISTING_FILTERS_TTL = 5.minutes

  class_methods do
    attr_writer :listing_filters_cache

    def listing_filters_cache
      @listing_filters_cache ||= ActiveSupport::Cache::RedisCacheStore.new(url: ENV['REDIS_URL'])
    end
  end

  # The [name, id] of each tag to offer, by name
  def listing_event_tag_options
    listing_filters['event_tags']
  end

  # The names of the local groups to offer, by name
  def listing_local_group_names
    listing_filters['local_group_names']
  end

  private

  def listing_filters
    Organisation.listing_filters_cache.fetch("listing-filters:#{id}", expires_in: LISTING_FILTERS_TTL) do
      event_ids = events_including_cohosted.hinted(Event::HOSTS_INDEX).live.publicly_visible.future_current_evergreen.pluck(:id)
      # distinct runs in Mongo, where plucking brought every tagship back in batches. Tags are shared by organisations, and
      # these are the ones on the events listed, rather than #event_tags, which reads the tagships of every event the
      # organisation ever had
      event_tag_ids = EventTagship.and(:event_id.in => event_ids).distinct(:event_tag_id)
      local_group_ids = Event.and(:id.in => event_ids).distinct(:local_group_id).compact
      {
        'event_tags' => EventTag.and(:id.in => event_tag_ids).order('name asc').pluck(:name, :id).map { |name, id| [name, id.to_s] },
        'local_group_names' => local_groups.and(:id.in => local_group_ids).order('name asc').pluck(:name)
      }
    end
  end
end
