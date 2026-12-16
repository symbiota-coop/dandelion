class Verdict
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  belongs_to_without_parent_validation :account
  belongs_to_without_parent_validation :gathering
  belongs_to_without_parent_validation :membership
  belongs_to_without_parent_validation :mapplication

  field :type, type: String
  field :reason, type: String


  validates_presence_of :type
  validates_uniqueness_of :account, scope: :mapplication

  before_validation do
    self.gathering = mapplication.gathering if mapplication
    self.membership = gathering.memberships.find_by(account: account) if gathering && account && !membership

    errors.add(:type, I18n.t('models.verdict.type_is_restricted_by_gathering_proposing_delay')) if (type == 'proposer') && gathering && gathering.proposing_delay && ((Time.now - mapplication.created_at) < gathering.proposing_delay.hours)

    errors.add(:type, I18n.t('models.verdict.type_requires_a_reason')) if (type == 'proposer') && gathering && gathering.require_reason_proposer && !reason
    errors.add(:type, I18n.t('models.verdict.type_requires_a_reason')) if (type == 'supporter') && gathering && gathering.require_reason_supporter && !reason
  end

  after_create do
    mapplication.accept if mapplication.acceptable? && mapplication.meets_threshold
  end

  def self.types
    %w[proposer supporter]
  end

  def self.proposers
    self.and(type: 'proposer')
  end

  def self.supporters
    self.and(type: 'supporter')
  end
end
