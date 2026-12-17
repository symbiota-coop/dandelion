# A session someone offers to one person or a small group, by arrangement rather than at a set time: bodywork,
# meditation, coaching and so on. Each says how to book it (an email address, phone number or booking link)
class PrivateSession
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  include SlugLookup
  include Geocoded
  include Taggable
  include Searchable

  extend Dragonfly::Model
  include ImageWithValidation

  def self.prewarmed_image_derivative_sizes
    %w[400x400# 800x800#]
  end

  belongs_to_without_parent_validation :account

  has_many :private_session_tagships, dependent: :destroy
  has_many :private_session_vouches, dependent: :destroy
  taggable tagships: :private_session_tagships, tag: :private_session_tag

  field :title, type: String
  field :slug, type: String
  field :description, type: String
  field :how_to_book, type: String
  field :delivery, type: String
  field :location, type: String
  field :coordinates, type: Array
  # Minutes: duration_min alone for one length, or both for a range
  field :duration_min, type: Integer
  field :duration_max, type: Integer
  field :max_participants, type: Integer
  # price for one price, or price_min and price_max for a sliding scale; none of them, no price given
  field :price, type: Float
  field :price_min, type: Float
  field :price_max, type: Float
  field :currency, type: String
  field :image_uid, type: String
  field :has_image, type: Boolean
  field :secret, type: Boolean
  # How many people have vouched for it, kept by PrivateSessionVouch, so lists needn't count each session's
  field :vouches_count, type: Integer, default: 0

  DELIVERY_VALUES = %w[in_person online either].freeze
  # A number, or a range of two (60, or 60-90), as the form takes length in minutes and price
  NUMBER_OR_RANGE = /\A(\d+(?:\.\d+)?)(?:-(\d+(?:\.\d+)?))?\z/

  validates_presence_of :title, :slug
  validates_uniqueness_of :slug
  validates_format_of :slug, with: /\A[a-z0-9-]+\z/
  validates_inclusion_of :delivery, in: DELIVERY_VALUES, allow_nil: true
  validates_numericality_of :max_participants, only_integer: true, greater_than_or_equal_to: 1, allow_nil: true
  validates_presence_of :location, if: :in_person?
  validates_inclusion_of :currency, in: FIAT_CURRENCIES

  before_validation do
    self.currency ||= default_currency
    self.location = nil if delivery == 'online'
    assign_duration_or_range if @duration_or_range_given
    assign_price_or_range if @price_or_range_given
    errors.add(:duration_or_range, I18n.t('models.private_session.duration_or_range_must_be_more_than_0_minutes')) if (duration_min && duration_min < 1) || (duration_max && duration_max < 1)
    errors.add(:price_or_range, I18n.t('models.private_session.price_or_range_must_not_be_below_0')) if [price, price_min, price_max].compact.any?(&:negative?)
    errors.add(:duration_or_range, I18n.t('models.private_session.duration_or_range_must_go_from_the_lower_to_the')) if duration_min && duration_max && duration_max <= duration_min
    errors.add(:price_or_range, I18n.t('models.private_session.price_or_range_must_go_from_the_lower_to_the')) if price_min && price_max && price_max <= price_min
    # However they were set: a range has both ends, and isn't beside a single price
    errors.add(:duration_or_range, I18n.t('models.private_session.duration_or_range_must_give_the_lower_number_of_a')) if duration_max && !duration_min
    errors.add(:price_or_range, I18n.t('models.private_session.price_or_range_must_give_both_ends_of_a_range')) if price_min.nil? != price_max.nil?
    errors.add(:price_or_range, I18n.t('models.private_session.price_or_range_must_be_a_price_or_a_range')) if price && (price_min || price_max)
  end

  after_validation do
    if location_changed?
      if location.present?
        geocode || (self.coordinates = nil)
      else
        self.coordinates = nil
      end
    end
  end

  def self.protected_attributes
    # Length and price are set through duration_or_range and price_or_range
    %w[coordinates has_image tag_names_cache vouches_count duration_min duration_max price price_min price_max]
  end

  # Length and price as the form takes them, a number or a range (TicketType's price_or_range does the same): stored
  # as numbers, so they can be sorted and compared
  def self.virtual_attributes
    super + %w[duration_or_range price_or_range]
  end

  def duration_or_range=(value)
    @duration_or_range = value
    @duration_or_range_given = true
  end

  def price_or_range=(value)
    @price_or_range = value
    @price_or_range_given = true
  end

  def duration_or_range
    return @duration_or_range if @duration_or_range_given

    number_or_range_text(duration_min, duration_max)
  end

  def price_or_range
    return @price_or_range if @price_or_range_given

    price ? number_text(price) : number_or_range_text(price_min, price_max)
  end

  # The tags shown on the session, from the cache Taggable keeps
  def tags
    tag_names_cache || []
  end

  def self.deliveries
    { '' => '', I18n.t('models.private_session.delivery_in_person') => 'in_person', I18n.t('models.private_session.delivery_online') => 'online', I18n.t('models.private_session.delivery_either') => 'either' }
  end

  def self.listed
    self.and(secret: false)
  end

  # Searched by the search page's Private sessions tab and its quick search, through the private_sessions Atlas Search
  # index (Searchable), which maps title and slug as autocomplete too
  def self.search_fields
    %w[title slug description tag_names_cache]
  end

  def self.autocomplete_fields
    %w[title slug]
  end

  def self.search_scope
    listed
  end

  # Those whose title, description or tags contain the text, case ignored: the private sessions list's search
  def self.matching(text)
    q = /#{Regexp.escape(text)}/i
    self.and('$or' => [{ title: q }, { description: q }, { tag_names_cache: q }])
  end

  def self.human_attribute_name(attr, options = {})
    {
      title: I18n.t('models.private_session.label_title'),
      slug: I18n.t('models.private_session.label_slug'),
      delivery: I18n.t('models.private_session.label_delivery'),
      duration_or_range: I18n.t('models.private_session.label_duration_or_range'),
      price_or_range: I18n.t('models.private_session.label_price_or_range'),
      max_participants: I18n.t('models.private_session.label_max_participants'),
      secret: I18n.t('models.private_session.label_secret')
    }[attr.to_sym] || super
  end

  def self.new_hints
    {
      slug: I18n.t('models.private_session.new_hint_slug'),
      how_to_book: I18n.t('models.private_session.new_hint_how_to_book'),
      description: I18n.t('models.private_session.new_hint_description'),
      location: I18n.t('models.private_session.new_hint_location'),
      max_participants: I18n.t('models.private_session.new_hint_max_participants'),
      duration_or_range: I18n.t('models.private_session.new_hint_duration_or_range'),
      price_or_range: I18n.t('models.private_session.new_hint_price_or_range'),
      image: I18n.t('models.private_session.new_hint_image'),
      secret: I18n.t('models.private_session.new_hint_secret')
    }
  end

  def self.edit_hints
    new_hints
  end

  def path
    "/ps/#{slug}"
  end

  # Coaching with Stephen Reid
  def title_with_name
    "#{title} with #{account.name}"
  end

  def in_person?
    delivery.in?(%w[in_person either])
  end

  def online?
    delivery.in?(%w[online either])
  end

  def one_to_one?
    max_participants == 1
  end

  # Paid to the person offering it, so not in tokens
  def self.currencies
    FIAT_CURRENCIES
  end

  # The offering account's own currency, if it has chosen one
  def default_currency
    (account.default_currency if account && account.default_currency.present?) || 'GBP'
  end

  def refresh_vouches_count
    set(vouches_count: private_session_vouches.count)
  end

  def duration_label
    I18n.t('models.private_session.duration_label', duration: number_or_range_text(duration_min, duration_max, '–')) if duration_min
  end

  # Nothing without a price. A range missing an end, which validation refuses, shows the end it has
  def price_label(symbol)
    prices = price ? [price] : [price_min, price_max].compact
    prices.map { |n| "#{symbol}#{number_text(n)}" }.join('–') if prices.any?
  end

  # Nothing without a maximum
  def group_size_label
    return unless max_participants

    one_to_one? ? '1-1' : I18n.t('models.private_session.group_size_label', max: max_participants)
  end

  private

  # 60 for 60.0, 12.50 for 12.5
  def number_text(number)
    number == number.to_i ? number.to_i.to_s : format('%.2f', number)
  end

  def number_or_range_text(low, high, dash = '-')
    return unless low

    [low, high].compact.map { |n| number_text(n) }.join(dash)
  end

  # The number or range typed, as its low and high ends ([60, 60] for 60), or nil if it isn't one. Spaces and en
  # dashes as people type them: '60 – 90' is 60-90
  def number_or_range_bounds(text)
    match = NUMBER_OR_RANGE.match(text.to_s.gsub(/\s+/, '').tr('–—', '--'))
    [match[1], match[2] || match[1]].map { |n| BigDecimal(n) } if match
  end

  def assign_duration_or_range
    self.duration_min = self.duration_max = nil
    return if @duration_or_range.blank?

    low, high = number_or_range_bounds(@duration_or_range)
    if !low || low != low.to_i || high != high.to_i
      errors.add(:duration_or_range, I18n.t('models.private_session.duration_or_range_must_be_a_number_of_minutes_like'))
    else
      self.duration_min = low.to_i
      self.duration_max = high.to_i if high != low
    end
  end

  def assign_price_or_range
    self.price = self.price_min = self.price_max = nil
    return if @price_or_range.blank?

    low, high = number_or_range_bounds(@price_or_range)
    if !low
      errors.add(:price_or_range, I18n.t('models.private_session.price_or_range_must_be_a_number_like_60_or'))
    elsif high == low
      self.price = low.to_f
    else
      self.price_min = low.to_f
      self.price_max = high.to_f
    end
  end
end
