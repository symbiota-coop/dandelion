class DiscountCode
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  belongs_to_without_parent_validation :codeable, polymorphic: true
  belongs_to_without_parent_validation :account, optional: true

  field :code, type: String
  field :description, type: String
  field :percentage_discount, type: Integer
  field :fixed_discount_amount, type: Float
  field :fixed_discount_currency, type: String
  field :filter, type: String
  field :maximum_uses, type: Integer

  validates_presence_of :code
  validates_uniqueness_of :code, scope: :codeable

  before_validation do
    errors.add(:percentage_discount, I18n.t('models.discount_code.percentage_discount_or_fixed_discount_must_be_present')) if !percentage_discount && !fixed_discount_amount
    errors.add(:percentage_discount, I18n.t('models.discount_code.percentage_discount_cannot_be_present_if_there_is_a')) if percentage_discount && fixed_discount_amount
    errors.add(:percentage_discount, I18n.t('models.discount_code.percentage_discount_must_be_positive')) if percentage_discount && percentage_discount <= 0
    errors.add(:percentage_discount, I18n.t('models.discount_code.percentage_discount_must_be_less_or_equal_to_100')) if percentage_discount && percentage_discount > 100
    errors.add(:fixed_discount_currency, I18n.t('models.discount_code.fixed_discount_currency_must_be_present_if_there_is_a')) if fixed_discount_amount && !fixed_discount_currency
    errors.add(:fixed_discount_amount, I18n.t('models.discount_code.fixed_discount_amount_must_be_positive')) if fixed_discount_amount && fixed_discount_amount <= 0
    errors.add(:maximum_uses, I18n.t('models.discount_code.maximum_uses_must_be_at_least_1_or_blank')) if maximum_uses && maximum_uses < 1
  end


  before_validation do
    self.code = code.upcase if code
  end

  has_many :orders, dependent: :nullify

  def self.codeable_types
    %w[Organisation Activity LocalGroup Event]
  end

  def fixed_discount
    Money.new(fixed_discount_amount * 100, fixed_discount_currency) if fixed_discount_amount && fixed_discount_currency
  end

  def applies_to?(event)
    event.all_discount_codes.include?(self)
  end

  # The terms in filter: the code only applies to ticket types whose names contain one
  def filters
    filter ? filter.downcase.split(',').map(&:strip) : []
  end

  def applies_to_ticket_type?(ticket_type)
    !filter || filters.any? { |term| ticket_type.name.to_s.downcase.include?(term) }
  end

  def exhausted?(excluding: nil)
    return false unless maximum_uses

    used = orders
    used = used.and(:id.ne => excluding.id) if excluding&.persisted?
    used.count >= maximum_uses
  end

  def self.fixed_discount_currencies
    CURRENCY_OPTIONS
  end

  def self.new_hints
    {
      description: I18n.t('models.discount_code.new_hint_description'),
      maximum_uses: I18n.t('models.discount_code.new_hint_maximum_uses'),
      percentage_discount: I18n.t('models.discount_code.new_hint_percentage_discount'),
      fixed_discount_amount: I18n.t('models.discount_code.new_hint_fixed_discount_amount'),
      filter: I18n.t('models.discount_code.new_hint_filter')
    }
  end

  def self.edit_hints
    {}.merge(new_hints)
  end
end
