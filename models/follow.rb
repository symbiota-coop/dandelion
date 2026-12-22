class Follow
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  belongs_to_without_parent_validation :follower, class_name: 'Account', inverse_of: :follows_as_follower
  belongs_to_without_parent_validation :followee, class_name: 'Account', inverse_of: :follows_as_followee

  field :starred, type: Boolean

  validates_uniqueness_of :followee, scope: :follower
  before_validation do
    errors.add(:followee, I18n.t('models.follow.followee_cannot_be_the_same_as_follower')) if follower.id == followee.id
  end

  def self.mutual(alice, bob)
    Follow.find_by(follower: alice, followee: bob) && Follow.find_by(follower: bob, followee: alice)
  end

  # Joining a gathering once made its members follow each other whether or not they had been let in
  # (Gathering#memberships_let_in), so whoever joined with the link, by a ticket or by an application a magic number of 0
  # accepted at once could see the others' 'People I follow' details. A follow doesn't say why it was made, so those
  # are told by when and between whom: Membership's after_create made them as the later of two members joined, from
  # each of the two who hadn't been added without applying, within moments of it. One made before then, or long after
  # (someone unfollowing and following again), was chosen, and one between members let in together somewhere is kept
  AUTOMATIC_WITHIN = 1.hour

  def self.made_by_joining_without_being_let_in
    may_follow = Hash.new { |hash, account_id| hash[account_id] = Set.new }
    may_be_followed = Hash.new { |hash, account_id| hash[account_id] = Set.new }
    candidates = []
    Gathering.only(:id, :account_id).each do |gathering|
      let_in = gathering.memberships_let_in.pluck(:id).to_set
      memberships = gathering.memberships.only(:id, :account_id, :created_at, :added_without_applying).index_by(&:account_id)
      memberships.each_value do |membership|
        next unless let_in.include?(membership.id)

        may_be_followed[membership.account_id] << gathering.id
        may_follow[membership.account_id] << gathering.id unless membership.added_without_applying
      end
      not_let_in = memberships.values.reject { |membership| let_in.include?(membership.id) }.map(&:account_id)
      next if not_let_in.empty?

      Follow.and(:follower_id.in => memberships.keys, :followee_id.in => memberships.keys)
            .any_of({ :follower_id.in => not_let_in }, { :followee_id.in => not_let_in })
            .only(:id, :follower_id, :followee_id, :created_at).each do |follow|
        follower = memberships[follow.follower_id]
        next if follower.added_without_applying

        joined_at = [follower.created_at, memberships[follow.followee_id].created_at]
        next if joined_at.include?(nil) || follow.created_at.nil?

        candidates << follow if follow.created_at.between?(joined_at.max, joined_at.max + AUTOMATIC_WITHIN)
      end
    end
    ids = candidates.reject { |follow| may_follow[follow.follower_id].intersect?(may_be_followed[follow.followee_id]) }.map(&:id)
    Follow.and(:id.in => ids)
  end

  # Destroyed one by one, so each follower's notification cache is refreshed. Returns how many went
  def self.remove_made_by_joining_without_being_let_in!
    follows = made_by_joining_without_being_let_in.to_a
    follows.each(&:destroy)
    follows.length
  end

  has_many :notifications, as: :notifiable, dependent: :destroy

  after_create do
    follower.account_notification_cache&.refresh_account_ids!
  end

  after_destroy do
    follower.account_notification_cache&.refresh_account_ids!
  end
end
