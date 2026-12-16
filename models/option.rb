class Option
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  belongs_to_without_parent_validation :gathering
  belongs_to_without_parent_validation :account

  field :name, type: String
  field :description, type: String
  field :capacity, type: Integer
  field :cost, type: Integer
  field :split_cost, type: Boolean
  field :type, type: String
  field :by_invitation, type: Boolean
  field :hide_members, type: Boolean
  field :order, type: Integer

  validates_presence_of :name

  has_many :optionships, dependent: :destroy

  has_many_through :members, through: :optionships, class_name: 'Account'

  has_many :notifications, as: :notifiable, dependent: :destroy
  after_create do
    notifications.create! circle: circle, type: 'created_option'
  end

  before_validation do
    self.cost = 0 unless cost # rubocop:disable Dandelion/CallbackDefault -- a form can blank it, which means the default
  end

  def circle
    gathering
  end

  def self.types
    %w[Tier Accommodation Transport Food Extra]
  end

  # A type (stored in English) in the page's language, as a select's options, and as a heading over its options
  def self.type_options
    types.map { |type| [type_name(type), type] }
  end

  def self.type_name(type)
    I18n.t("models.option.types.#{type.to_s.downcase}", default: type.to_s)
  end

  def self.type_in_sentence(type)
    I18n.t("models.option.types_in_sentence.#{type.to_s.downcase}", default: type.to_s.downcase)
  end

  def self.type_heading(type)
    I18n.t("models.option.type_headings.#{type.to_s.downcase}", default: type.to_s)
  end

  def self.icon(type)
    case type
    when 'Tier'
      'bi-grid-fill'
    when 'Accommodation'
      'bi-house-door'
    when 'Transport'
      'bi-bus-front'
    when 'Food'
      'bi-cup-hot'
    when 'Extra'
      'bi-plus-square-fill'
    end
  end

  def icon
    Option.icon(type)
  end

  def cost_per_person
    if split_cost
      (cost.to_f / optionships.count).round if optionships.exists?
    else
      cost
    end
  end

  def full?
    capacity && optionships.count >= capacity
  end

  after_save do
    optionships.each { |optionship| optionship.membership.update_requested_contribution }
  end

  def self.human_attribute_name(attr, options = {})
    {
      split_cost: I18n.t('models.option.label_split_cost')
    }[attr.to_sym] || super
  end
end
