class Optionship
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  # Capacity and one optionship each are checked against the option's others, so no other is saved meanwhile
  include RecordLock.on_insert(:option)

  belongs_to_without_parent_validation :account
  belongs_to_without_parent_validation :option
  belongs_to_without_parent_validation :gathering
  belongs_to_without_parent_validation :membership

  def self.assignable_foreign_keys
    %w[account_id option_id]
  end

  validates_uniqueness_of :account, scope: :option

  before_validation do
    self.membership = gathering.memberships.find_by(account: account) if gathering && account && membership&.account_id != account_id
    # Only someone joining it fills it: one of its members, saved again, keeps their place
    errors.add(:option, I18n.t('models.optionship.option_is_full')) if option && option.capacity && (new_record? || option_id_changed?) && (option.optionships.count >= option.capacity)
  end

  validates_same_parent :option, via: :gathering

  after_save { option.optionships.each { |optionship| optionship.membership.update_requested_contribution } }
  after_destroy { option.optionships.each { |optionship| optionship.membership.try(:update_requested_contribution) } }
end
