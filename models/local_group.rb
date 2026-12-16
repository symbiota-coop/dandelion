class LocalGroup
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  include Subgroup

  extend Dragonfly::Model

  belongs_to_without_parent_validation :organisation
  belongs_to_without_parent_validation :account

  field :name, type: String
  field :intro_text, type: String
  field :geometry, type: String
  field :area, type: Hash
  field :hide_members, type: Boolean
  field :type, type: String
  field :slug, type: String

  validates_presence_of :geometry

  has_many :discount_codes, class_name: 'DiscountCode', as: :codeable, dependent: :destroy

  has_many :events, dependent: :nullify
  has_many :local_groupships, dependent: :destroy
  has_many :pmails_as_mailable, class_name: 'Pmail', as: :mailable, dependent: :destroy
  has_many :pmails_as_exclusion, class_name: 'Pmail', inverse_of: :local_group, dependent: :nullify

  # Its URLs are under its organisation's, as its slug is unique only within the organisation
  def path
    "/o/#{organisation.slug}/lg/#{slug}"
  end

  with_options class_name: 'Account', through: :local_groupships do
    has_many_through :members
    has_many_through :subscribed_members, conditions: { unsubscribed: false }
    has_many_through :unsubscribed_members, conditions: { unsubscribed: true }
    has_many_through :admins, conditions: { admin: true }
    has_many_through :admins_receiving_feedback, conditions: { admin: true, receive_feedback: true }
  end

  embeds_many :polygons

  after_create :add_organisation_members_within

  before_validation do
    g = JSON.parse(geometry)
    unless g['coordinates']
      g = g['features'].first['geometry']
      self.geometry = g.to_json
    end
    unless %w[Polygon MultiPolygon].include?(g['type'])
      errors.add(:geometry, I18n.t('models.local_group.geometry_must_be_a_geojson_polygon_or_multipolygon'))
      next
    end

    # area is the GeoJSON geometry itself, for the organisation_id_1_area_2dsphere index:
    # a 2dsphere index can't index an array of GeoJSON objects like polygons
    self.area = { 'type' => g['type'], 'coordinates' => g['coordinates'] }

    # Each polygon keeps all its rings, so holes stay holes
    polygon_attributes = (g['type'] == 'Polygon' ? [g['coordinates']] : g['coordinates']).map do |polygon|
      { coordinates: polygon }
    end

    # Association assignment is queued with the parent save. Unlike clear or
    # destroy_all, it does not persist the removal of existing polygons when a
    # validation later rejects the local group update.
    assign_attributes(polygons: polygon_attributes)

    errors.add(:geometry, I18n.t('models.local_group.geometry_is_invalid_unable_to_create_valid_polygons')) if geometry.present? && (polygons.empty? || polygons.any? { |p| !p.valid? })

    # The 2dsphere index rejects shapes MongoDB considers invalid (crossing edges, unclosed rings),
    # so check the shape with a query that parses it the same way but matches nothing
    begin
      LocalGroup.and(_id: nil, area: { '$geoIntersects' => { '$geometry' => area } }).first
    rescue Mongo::Error::OperationFailure
      errors.add(:geometry, I18n.t('models.local_group.geometry_is_not_a_valid_shape_check_for'))
    end
  rescue StandardError => e
    errors.add(:geometry, e)
  end

  # The shape is stored three times (geometry, area and polygons), up to megabytes for a detailed one, so lists that
  # show names and links leave it out. Validation parses geometry, so a record loaded this way can't be saved
  def self.without_heavy_fields
    without(:geometry, :area, :polygons)
  end

  def event_feedbacks
    EventFeedback.and(:event_id.in => events.pluck(:id))
  end

  def organisation_members_within
    organisation.members.and(coordinates: { '$geoWithin' => { '$geometry' => JSON.parse(geometry) } })
  end

  def add_organisation_members_within
    organisation_members_within.each do |account|
      local_groupships.find_or_create_by(account: account).set(unsubscribed: false)
    end
  end
  handle_asynchronously :add_organisation_members_within

  def self.human_attribute_name(attr, options = {})
    {
      slug: I18n.t('models.local_group.label_slug'),
      hide_members: I18n.t('models.local_group.label_hide_members')
    }[attr.to_sym] || super
  end

  def self.new_hints
    {
      geometry: I18n.t('models.local_group.new_hint_geometry')
    }
  end

  def self.edit_hints
    {}.merge(new_hints)
  end
end
