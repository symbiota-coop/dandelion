class TicketType
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  include PublicToken

  belongs_to_without_parent_validation :event
  belongs_to_without_parent_validation :ticket_group, optional: true

  field :name, type: String
  field :description, type: String
  field :price, type: Float
  field :quantity, type: Integer
  field :order, type: Integer
  field :hidden, type: Boolean
  field :range_min, type: Float
  field :range_max, type: Float
  field :max_quantity_per_transaction, type: Integer
  field :minimum_monthly_donation, type: Float
  field :sales_end, type: Time
  field :sold_out_cache, type: Mongoid::Boolean
  field :slots, type: Integer, default: 1

  # The event form offers these, with Other for any other number. Each one says what it does to capacity, and they
  # start with a word, so a stray keystroke on the select can't land on 0 or 2
  SLOTS = { add_on: 0, standard: 1, couple: 2 }.freeze

  # The places a ticket of this type takes up, in the viewer's language
  def self.slots_choices
    SLOTS.map { |name, slots| [I18n.t("models.ticket_type.slots_#{name}"), slots] }
  end

  # e.g. "For followers only [=Leader*1.1:15]"
  QUANTITY_FORMULA = /
    \s*
    \[
      \s*=\s*
      ([^*\]]*?\S[^*\]]*?)
      \s*\*\s*
      (\d+(?:\.\d+)?)
      (?:\s*:\s*(\d+))?
    \s*\]
    \s*\z
  /x

  def self.protected_attributes
    %w[token]
  end

  def self.assignable_foreign_keys
    %w[ticket_group_id]
  end

  def self.virtual_attributes
    %w[price_or_range price_or_range_submitted]
  end

  attr_writer :price_or_range
  attr_accessor :price_or_range_submitted

  def price_or_range
    @price_or_range || (
      if range_min && range_max
        "#{range_min.to_i == range_min ? range_min.to_i : range_min}-#{range_max.to_i == range_max ? range_max.to_i : range_max}"
      end
    ) || (price.to_i == price ? price.to_i : price)
  end

  has_many :tickets, dependent: :nullify
  has_many :ticket_type_waitships, dependent: :destroy
  has_many :photos, as: :photoable, dependent: :destroy

  validates_presence_of :name, :quantity
  validates_same_parent :ticket_group, via: :event

  before_validation do
    if @price_or_range_submitted
      self.price = nil
      self.range_min = nil
      self.range_max = nil
      if @price_or_range
        if @price_or_range.to_s.include?('-')
          r_min, r_max = @price_or_range.to_s.split('-')
          self.range_min = r_min if floaty?(r_min)
          self.range_max = r_max if floaty?(r_max)
        elsif floaty?(@price_or_range)
          self.price = @price_or_range
        end
      end
    end
    self.slots = 1 if self[:slots].nil?

    errors.add(:event, I18n.t('models.ticket_type.event_cannot_be_changed')) if persisted? && event_id_changed?
    errors.add(:range_min, I18n.t('models.ticket_type.range_min_must_not_be_0')) if range_min && range_min < 0
    errors.add(:range_max, I18n.t('models.ticket_type.range_max_must_not_be_0')) if range_max && range_max < 0
    errors.add(:range_max, I18n.t('models.ticket_type.range_max_must_be_range_min')) if range_min && range_max && range_max <= range_min
    errors.add(:price, I18n.t('models.ticket_type.price_must_not_be_0')) if price && price < 0
    errors.add(:quantity, I18n.t('models.ticket_type.quantity_must_not_be_0')) if quantity && quantity < 0
    errors.add(:max_quantity_per_transaction, I18n.t('models.ticket_type.max_quantity_per_transaction_must_not_be_0')) if max_quantity_per_transaction && max_quantity_per_transaction < 0
    errors.add(:slots, I18n.t('models.ticket_type.slots_must_not_be_0')) if self[:slots] && self[:slots] < 0
  end

  after_save do
    # Nested attributes save every ticket type on the event form, changed or not
    if event && previous_changes.any?
      event.refresh_sold_out_cache_and_notify_waitlist
      event.set_browsable
    end
  end
  after_destroy do
    if event && !event.flagged_for_destroy?
      event.refresh_sold_out_cache_and_notify_waitlist
      event.set_browsable
    end
  end

  def range
    range_min && range_max ? [range_min, range_max] : nil
  end

  # Whether account gives less each month than this ticket type asks of its buyers (minimum_monthly_donation)
  def monthly_donation_too_low?(account)
    return false unless minimum_monthly_donation
    return true unless account && (organisationship = event.organisation.organisationships.find_by(account: account))
    return true unless organisationship.monthly_donation_amount

    Money.new(organisationship.monthly_donation_amount * 100, organisationship.monthly_donation_currency) < Money.new(minimum_monthly_donation * 100, event.currency)
  end

  def sales_ended?
    sales_end.present? && Time.now > sales_end
  end

  def sold_out?
    return true if event&.sales_closed_due_to_event_end?

    number_of_tickets_available_in_single_purchase <= 0 || sales_ended?
  end

  def tickets_available?
    return false if event&.sales_closed_due_to_event_end?

    number_of_tickets_available_in_single_purchase >= 1 && !sales_ended?
  end

  def refresh_sold_out_cache_and_notify_waitlist
    was_sold_out = sold_out_cache.nil? ? sold_out? : sold_out_cache
    now_sold_out = sold_out?
    set(sold_out_cache: now_sold_out) unless sold_out_cache == now_sold_out
    event.send_ticket_type_waitlist_tickets_available(id) if was_sold_out && !now_sold_out && event
  end

  def floaty?(obj)
    !Float(obj).nil?
  rescue StandardError
    false
  end

  def public_description
    return description unless quantity_formula

    text = description.to_s.sub(QUANTITY_FORMULA, '').strip
    text unless text.empty?
  end

  def quantity_formula
    return unless (match = QUANTITY_FORMULA.match(description.to_s))

    name = match[1].strip
    return if name.empty?

    multiplier = match[2].to_f
    return unless multiplier.finite?

    { name: name, multiplier: multiplier, min: match[3] ? match[3].to_i : 0 }
  end

  def effective_quantity
    formula = quantity_formula
    return quantity unless formula

    released = [(quantity_formula_linked_sold * formula[:multiplier]).round(6).floor, formula[:min]].max
    [quantity, released].compact.min
  end

  def remaining
    (effective_quantity || 0) - sold_count
  end

  def remaining_including_made_available
    (effective_quantity || 0) - tickets.count
  end

  def slots
    self[:slots].nil? ? 1 : self[:slots]
  end

  def tickets_from_places(places)
    return if places.nil?
    return if slots.zero?

    places / slots
  end

  # Resolve the ticket group through the event so it shares the event's
  # memoised ticket counts rather than lazily loading a separate Event instance.
  def ticket_group_places_remaining
    return unless ticket_group_id

    # From to_a, as in Event#slots_taken
    group = event.ticket_groups.to_a.detect { |ticket_group| ticket_group.id == ticket_group_id } if event
    group ||= ticket_group
    group&.places_remaining
  end

  def wiser_remaining
    [remaining, tickets_from_places(ticket_group_places_remaining), tickets_from_places(event&.places_remaining)].compact.min
  end

  def number_of_tickets_available_in_single_purchase
    [remaining, tickets_from_places(ticket_group_places_remaining), tickets_from_places(event&.places_remaining), max_quantity_per_transaction || nil].compact.min
  end

  private

  def sold_count
    event ? event.ticket_counts[id] : tickets.and(made_available_at: nil).count
  end

  def quantity_formula_linked_sold
    formula = quantity_formula
    return 0 unless formula && event

    needle = formula[:name].downcase
    event.ticket_types.to_a.sum do |other|
      next 0 if other.id == id
      next 0 unless other.name.to_s.downcase.include?(needle)

      event.ticket_counts[other.id]
    end
  end
end
