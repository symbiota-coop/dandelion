class Carousel
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  include Taggable

  taggable tagships: :carouselships, tag: :event_tag

  belongs_to_without_parent_validation :organisation

  field :name, type: String
  field :weeks, type: Integer
  field :o, type: Integer
  field :hidden, type: Boolean
  field :button, type: Boolean

  validates_presence_of :name

  # The most carousel buttons an events listing filters by at once. Each button toggles its carousel in the URL, so n
  # buttons make 2^n listing URLs for crawlers to work through; with more in the query string, the rightmost count
  MAX_SELECTED = 5

  # carousel_ids from a query string, as strings, without blanks or repeats, keeping the rightmost MAX_SELECTED
  def self.selected_ids(ids)
    ids = case ids
          when Array then ids
          when Hash then ids.values
          else [ids]
          end
    ids = ids.flat_map { |id| id.is_a?(Hash) ? id.values : [id] }.map(&:to_s).reject(&:blank?)
    ids.reverse.uniq.reverse.last(MAX_SELECTED)
  end

  def self.new_hints
    {
      weeks: 'Show events up to this many weeks from now'
    }
  end

  def self.edit_hints
    {}.merge(new_hints)
  end

  def self.human_attribute_name(attr, options = {})
    {
      button: 'Show button',
      hidden: 'Hide carousel'
    }[attr] || super
  end

  has_many :carouselships, dependent: :destroy
  has_many_through :event_tags, through: :carouselships

  after_destroy do
    Event.collection.update_many(
      { 'deleted_at' => nil, 'carousel_ids' => id },
      { '$pull' => { 'carousel_ids' => id } }
    )
  end

  before_validation do
    self.weeks = 8 unless weeks # rubocop:disable Dandelion/CallbackDefault -- a form can blank it, which means the default
  end

  def sync_tagged_event_carousel_ids(event_tag_id)
    return unless organisation && event_tag_id

    event_ids = EventTagship.and(event_tag_id: event_tag_id).pluck(:event_id)
    return if event_ids.empty?

    organisation.events_including_cohosted.and(:id.in => event_ids).each(&:sync_carousel_ids!)
  end
  handle_asynchronously :sync_tagged_event_carousel_ids

  def events(minimal: false)
    future_events = organisation.events_including_cohosted.live.publicly_visible.future_current_evergreen.and(:start_time.lt => weeks.weeks.from_now).and(hide_from_carousels: false).and(has_image: true).and(carousel_ids: id)
    past_events = organisation.events_including_cohosted.live.publicly_visible.past.and(has_recording: true).and(hide_from_carousels: false).and(has_image: true).and(carousel_ids: id)

    unless minimal
      future_events = future_events.and(minimal_only: false)
      past_events = past_events.and(minimal_only: false)
    end

    (future_events.limit(20) + past_events.limit(20)).uniq
  end
end
