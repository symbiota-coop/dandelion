class Spend
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  belongs_to_without_parent_validation :team
  belongs_to_without_parent_validation :gathering
  belongs_to_without_parent_validation :account
  belongs_to_without_parent_validation :membership

  field :item, type: String
  field :amount, type: Integer
  field :reimbursed, type: Boolean

  def self.protected_attributes
    %w[reimbursed]
  end

  def self.assignable_foreign_keys
    %w[team_id account_id]
  end

  validates_presence_of :item, :amount

  before_validation do
    self.membership = gathering.memberships.find_by(account: account) if gathering && account && membership&.account_id != account_id
  end

  validates_same_parent :team, via: :gathering

  has_many :notifications, as: :notifiable, dependent: :destroy
  after_create do
    notifications.create! circle: circle, type: 'created_spend'
  end

  def circle
    gathering
  end

  def self.human_attribute_name(attr, options = {})
    {
      amount: I18n.t('models.spend.label_amount'),
      account_id: I18n.t('models.spend.label_account_id')
    }[attr.to_sym] || super
  end
end
