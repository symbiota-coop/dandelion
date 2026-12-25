class Shift
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  belongs_to_without_parent_validation :role
  belongs_to_without_parent_validation :rslot
  belongs_to_without_parent_validation :rota
  belongs_to_without_parent_validation :gathering
  belongs_to_without_parent_validation :account, optional: true
  belongs_to_without_parent_validation :membership, optional: true

  def self.taken
    self.and(:account.ne => nil)
  end

  def self.untaken
    self.and(account: nil)
  end

  def self.in_rota(rota)
    self.and(rota: rota)
  end

  def self.assignable_foreign_keys
    %w[account_id role_id rslot_id]
  end

  validates_uniqueness_of :rslot, scope: :role

  before_validation do
    self.gathering = rota.gathering if rota && !gathering
    if gathering && account && (membership&.account_id != account_id || membership&.gathering_id != gathering_id)
      self.membership = gathering.memberships.find_by(account: account)
    elsif !account
      self.membership = nil
    end

    errors.add(:account, I18n.t('models.shift.account_must_be_a_member_of_the_same')) if account && gathering && membership&.gathering_id != gathering_id
  end

  validates_same_parent :role, via: :rota
  validates_same_parent :rslot, via: :rota

  has_many :notifications, as: :notifiable, dependent: :destroy
  after_create do
    notifications.create! circle: circle, type: 'signed_up_to_a_shift' if account
  end

  def worth
    rslot.worth * role.worth
  end

  def description
    "#{rota.name}: #{role.name}, #{rslot.name}"
  end

  # A shift marked not needed has no one in it
  def title
    account ? I18n.t('models.shift.title', name: account.name, rota: rota.name) : I18n.t('models.shift.title_not_needed', rota: rota.name)
  end

  def circle
    rota.gathering
  end

  def rslot_ids
    [''] + rota.rslots.map { |rslot| [rslot.name, rslot.id] }
  end

  def role_ids
    [''] + rota.roles.map { |role| [role.name, role.id] }
  end
end
