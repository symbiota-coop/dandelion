class Membership
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  include MembershipRows
  # The member limit and one membership each are checked against the gathering's others, so no other is saved meanwhile
  include RecordLock.on_insert(:gathering)

  belongs_to_without_parent_validation :gathering
  belongs_to_without_parent_validation :account, class_name: 'Account', inverse_of: :memberships
  belongs_to_without_parent_validation :added_by, class_name: 'Account', inverse_of: :memberships_added, optional: true
  belongs_to_without_parent_validation :admin_status_changed_by, class_name: 'Account', inverse_of: :memberships_admin_status_changed, optional: true
  belongs_to_without_parent_validation :mapplication, optional: true

  field :paid, type: Integer
  field :desired_threshold, type: Integer
  field :requested_contribution, type: Integer, default: 0
  field :invitations_granted, type: Integer
  field :shift_points_required, type: Float
  field :answers, type: Array

  %w[admin unsubscribed hide_from_sidebar added_without_applying].each do |b|
    field b.to_sym, type: Boolean
  end

  # Who in the gathering a member shares each of these with, beyond what their profile's privacy already shows: nil
  # (no one more), 'admins' or 'members'. Only the member chooses (POST /g/:slug/sharing): anyone can be added to a
  # gathering by email, so being in one never shares anything by itself
  SHARED_DETAILS = %w[phone dietary_requirements location].freeze
  SHARED_WITH = %w[admins members].freeze
  SHARED_DETAILS.each do |detail|
    field :"#{detail}_shared_with", type: String
    validates :"#{detail}_shared_with", inclusion: { in: SHARED_WITH, allow_nil: true }
  end
  # When the member last chose, so the gathering asks them until they have
  field :sharing_chosen_at, type: Time

  # Whether they were told of joining by the fixed email rather than the gathering's own (send_email), so its page shows
  # them its welcome message until they've chosen what they share
  field :welcome_on_page, type: Boolean

  # The levels that share a detail with a member of the gathering who is (or isn't) its admin
  def self.shared_with_levels(gathering_admin)
    gathering_admin ? SHARED_WITH : ['members']
  end

  # What each level is called, for the sharing form
  def self.shared_with_label(level)
    { 'admins' => I18n.t('models.membership.shared_with_admins'), 'members' => I18n.t('models.membership.shared_with_members') }.fetch(level)
  end

  def shares?(detail, gathering_admin:)
    self.class.shared_with_levels(gathering_admin).include?(send("#{detail}_shared_with"))
  end

  validates_uniqueness_of :account, scope: :gathering
  # Whole numbers of the gathering's currency, and of people; a blank invitations_granted falls back to the gathering's
  validates :paid, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :invitations_granted, numericality: { only_integer: true, greater_than_or_equal_to: 0, allow_nil: true }
  # Shifts can be worth fractions of a point; blank means not set yet
  validates :shift_points_required, numericality: { greater_than_or_equal_to: 0, less_than: Float::INFINITY, allow_nil: true }

  before_validation do
    errors.add(:gathering, :full) if new_record? && gathering.member_limit && (gathering.memberships(true).count >= gathering.member_limit)
    self.desired_threshold = 0 if desired_threshold && (desired_threshold < 0)
    # Only when nothing was given: a value that isn't a number (also nil once cast) is left for the validation to refuse
    self.paid = 0 if paid_before_type_cast.nil? # rubocop:disable Dandelion/CallbackDefault -- a form can blank it, which means the default
  end

  before_create do
    # Stored rather than derived from added_by_id, which is nullified if the adder deletes their account
    # Applications submitted while signed out for an existing account don't count as the account holder applying
    # Buying a ticket to an event linked to the gathering doesn't count either (joined_by_ticket)
    self.added_without_applying = (added_by_id || mapplication&.submitted_signed_out || joined_by_ticket) && !gathering.mapplications.and(account_id: account_id, :submitted_signed_out.ne => true).exists? ? true : false
  end

  attr_accessor :prevent_notifications, :joined_by_ticket

  has_many :notifications, as: :notifiable, dependent: :destroy
  after_create do
    notifications.create! circle: circle, type: 'joined_gathering' unless prevent_notifications
    gathering.set(membership_count: gathering.memberships.count)
    follow_members_let_in
    if (general = gathering.teams.find_by(name: 'General'))
      general.teamships.create! account: account, gathering: gathering, prevent_notifications: true
    end
    account.account_notification_cache&.refresh_gathering_ids!
  end

  # Following grants access to 'People I follow' details, so members follow each other automatically only if both were let
  # in (Gathering#memberships_let_in): otherwise anyone who joined with the link would see everyone's, and those of
  # whoever joined later. And only on behalf of those who chose to join
  def follow_members_let_in
    let_in = gathering.memberships_let_in.to_a
    return unless let_in.any? { |membership| membership.id == id }

    let_in.each do |membership|
      next if membership.account_id == account_id

      Follow.create follower: membership.account, followee: account unless membership.added_without_applying
      Follow.create follower: account, followee: membership.account unless added_without_applying
    end
  end

  def circle
    gathering
  end

  # A gathering keeps at least one admin of its own, so its only admin can't leave, be removed or be unadmined
  def only_admin?
    admin? && !gathering.memberships.and(admin: true, :id.ne => id).exists?
  end

  # However the membership goes (leaving, being removed, the account being deleted), the gathering's only admin stays,
  # unless the gathering itself is being deleted. The check and the delete hold the gathering's lock, so two admins
  # going at once can't each see the other stay. destroy returns false when it refuses
  around_destroy :keep_the_only_admin
  def keep_the_only_admin(&)
    return yield if gathering.nil? || gathering.flagged_for_destroy?

    RecordLock.hold(gathering) { yield unless only_admin? }
  end

  # The gathering's own welcome email is its admins' words and links, so it goes only to someone who asked to join, at an
  # address they've shown is theirs. Anyone can add an address to a gathering they've made, or join one with someone
  # else's, so other new members get a short fixed email, and see the welcome message on the gathering's page
  def welcome_by_email?
    account.email_confirmed? && !added_without_applying
  end

  after_create :send_email
  def send_email
    return send_added_email unless welcome_by_email?

    account = self.account
    gathering = self.gathering

    sign_in_details = lambda do
      if account.has_signed_in?
        I18n.t('models.membership.sign_in_html', url: "#{ENV['BASE_URI']}/g/#{gathering.slug}?link_token=%recipient.token%")
      else
        I18n.t('models.membership.finish_setting_up_html', url: "#{ENV['BASE_URI']}/accounts/edit?link_token=%recipient.token%&slug=#{gathering.slug}")
      end
    end

    Mailer.deliver(to: account, subject: -> { I18n.t('models.membership.welcome_subject', gathering_name: gathering.name) },
                   html: -> { gathering.welcome_email_html(sign_in_details.call) })
  end
  handle_asynchronously :send_email

  def send_added_email
    set(welcome_on_page: true)
    # Removing and adding someone again, or adding them to one gathering after another, doesn't keep emailing them
    return unless RecipientLimit.allow?(:added_to_gathering, account.email)

    Mailer.deliver(
      :added_to_gathering,
      to: account,
      subject: -> { I18n.t(added_by ? 'models.membership.added_subject' : 'models.membership.joined_subject') },
      locals: { account: account, gathering: gathering, added_by: added_by }
    )
  end

  def welcome_message_to_show?
    welcome_on_page && !sharing_chosen_at && gathering.custom_welcome_email?
  end

  after_destroy do
    # Only create notification if account is not being destroyed (voluntary leave vs. account deletion)
    account.notifications_as_notifiable.create! circle: gathering, type: 'left_gathering' if account && !account.flagged_for_destroy? && gathering && !gathering.flagged_for_destroy?
    gathering.set(membership_count: gathering.memberships.count)
    if mapplication
      mapplication.prevent_notifications = true
      mapplication.destroy
    end
    %w[teams tactivities mapplications].each do |items|
      gathering.send(items).each do |item|
        item.subscriptions.and(account: account).destroy_all
      end
    end
    account.account_notification_cache&.refresh_gathering_ids!
  end

  def smart_invitations_granted
    invitations_granted || gathering.invitations_granted
  end

  def invitations_remaining
    smart_invitations_granted - invitations_extended
  end

  has_many :verdicts, dependent: :destroy
  has_many :payments, dependent: :nullify

  # Timetable
  has_many :tactivities, dependent: :destroy
  has_many :attendances, dependent: :destroy
  # Teams
  has_many :teamships, dependent: :destroy
  # Rotas
  has_many :shifts, dependent: :destroy
  # Options
  has_many :optionships, dependent: :destroy
  # Budget
  has_many :spends, dependent: :destroy
  #  Inventory
  has_many :inventory_items, dependent: :nullify

  def calculate_requested_contribution
    c = 0
    optionships.each do |optionship|
      c += optionship.option&.cost_per_person.to_i unless optionship.flagged_for_destroy?
    end
    c
  end

  def update_requested_contribution
    set(requested_contribution: calculate_requested_contribution)
  end

  # Merging accounts (Account#merge): the victim's membership of the same gathering goes with the victim, so this one
  # takes its rows (shifts, attendances, payments...), which would go with it, and what it was granted and paid
  def absorb_duplicate!(victim)
    set(admin: true) if victim.admin
    inc(paid: victim.paid) if victim.paid.to_i.positive?
    set(mapplication_id: victim.mapplication_id) if victim.mapplication_id && !mapplication_id
    # Its after_destroy destroys its mapplication, which may now be this one's
    victim.set(mapplication_id: nil)
    absorb_has_many!(victim)
    update_requested_contribution
  end

  def owes_contribution?
    requested_contribution.to_i.positive? && paid.to_i < requested_contribution
  end

  # The sharing fields are the member's own choice, made only through POST /g/:slug/sharing
  def self.protected_attributes
    %w[admin sharing_chosen_at welcome_on_page] + SHARED_DETAILS.map { |detail| "#{detail}_shared_with" }
  end
end
