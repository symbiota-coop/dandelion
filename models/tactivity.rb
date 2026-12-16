class Tactivity
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  extend Dragonfly::Model
  include ImageWithValidation

  belongs_to_without_parent_validation :timetable
  belongs_to_without_parent_validation :account, class_name: 'Account', inverse_of: :tactivities
  belongs_to_without_parent_validation :gathering
  belongs_to_without_parent_validation :membership

  belongs_to_without_parent_validation :space, optional: true
  belongs_to_without_parent_validation :tslot, optional: true
  belongs_to_without_parent_validation :scheduled_by, class_name: 'Account', inverse_of: :tactivities_scheduled, optional: true

  field :name, type: String
  field :description, type: String
  field :image_uid, type: String
  field :has_image, type: Boolean

  def self.protected_attributes
    %w[has_image]
  end

  def self.assignable_foreign_keys
    %w[space_id tslot_id]
  end

  def self.prewarmed_image_derivative_sizes
    %w[400x400]
  end

  def tslot_ids
    [''] + timetable.tslots.map { |tslot| [tslot.name, tslot.id] }
  end

  def space_ids
    [''] + timetable.spaces.map { |space| [space.name, space.id] }
  end

  has_many :posts, as: :commentable, dependent: :destroy
  has_many :subscriptions, as: :commentable, dependent: :destroy
  has_many :comments, as: :commentable, dependent: :destroy
  has_many :comment_reactions, as: :commentable, dependent: :destroy

  before_validation do
    self.timetable = space.timetable if space && !timetable
    self.gathering = timetable.gathering if timetable
    self.membership = gathering.memberships.find_by(account: account) if gathering && account && !membership

    self.space = nil if tslot.nil?
    self.tslot = nil if space.nil?

    errors.add(:space, I18n.t('models.tactivity.space_must_belong_to_the_same_timetable')) if space && timetable && space.timetable_id != timetable_id
    errors.add(:tslot, I18n.t('models.tactivity.tslot_must_belong_to_the_same_timetable')) if tslot && timetable && tslot.timetable_id != timetable_id
  end

  validates_presence_of :name
  validates_uniqueness_of :space, scope: :tslot, allow_nil: true

  has_many :attendances, dependent: :destroy

  has_many_through :attendees, through: :attendances, class_name: 'Account'

  def discussers
    gathering.discussers.and(:id.in => attendances.pluck(:account_id) + [account.id])
  end

  has_many :notifications, as: :notifiable, dependent: :destroy
  after_create do
    notifications.create! circle: circle, type: 'created_tactivity'
  end

  def circle
    timetable.gathering
  end

  def self.human_attribute_name(attr, options = {})
    {
      name: I18n.t('models.tactivity.label_name'),
      tslot_id: I18n.t('models.tactivity.label_tslot_id')
    }[attr.to_sym] || super
  end
end
