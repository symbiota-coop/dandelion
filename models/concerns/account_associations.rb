module AccountAssociations
  extend ActiveSupport::Concern

  included do
    has_one :account_recommendation_cache, dependent: :destroy
    has_one :account_notification_cache, dependent: :destroy

    has_many :drafts, dependent: :destroy

    has_many :rpayments, dependent: :nullify

    has_many :stripe_charges

    has_many :account_contributions, dependent: :destroy

    has_many :sign_ins, dependent: :destroy

    has_many :pmails, dependent: :nullify

    has_many :uploads, dependent: :destroy

    has_many :organisations, dependent: :nullify
    has_many :organisations_as_referrer, class_name: 'Organisation', inverse_of: :referrer, dependent: :nullify
    has_many :organisations_as_reward_claimer, class_name: 'Organisation', inverse_of: :reward_claimer, dependent: :nullify
    has_many :organisationships, class_name: 'Organisationship', inverse_of: :account, dependent: :destroy

    has_many :creditings, dependent: :nullify

    has_many :activity_applications, class_name: 'ActivityApplication', inverse_of: :account, dependent: :destroy
    has_many :statused_activity_applications, class_name: 'ActivityApplication', inverse_of: :statused_by, dependent: :nullify

    has_many :events, class_name: 'Event', inverse_of: :account, dependent: :nullify
    has_many :events_coordinating, class_name: 'Event', inverse_of: :coordinator, dependent: :nullify
    has_many :events_revenue_sharing, class_name: 'Event', inverse_of: :revenue_sharer, dependent: :nullify
    has_many :events_organising, class_name: 'Event', inverse_of: :organiser, dependent: :nullify
    has_many :events_last_saver, class_name: 'Event', inverse_of: :last_saved_by, dependent: :nullify
    has_many :event_stars, dependent: :destroy
    has_many :event_facilitations, dependent: :destroy
    has_many :waitships, dependent: :destroy
    has_many :ticket_type_waitships, dependent: :destroy
    has_many :event_feedbacks, dependent: :nullify

    has_many :activities, dependent: :nullify
    has_many :activityships, dependent: :destroy

    has_many :local_groups, dependent: :nullify
    has_many :local_groupships, dependent: :destroy

    has_many :gatherings, dependent: :nullify

    has_many :mapplications, class_name: 'Mapplication', inverse_of: :account, dependent: :destroy
    has_many :mapplications_processed, class_name: 'Mapplication', inverse_of: :processed_by, dependent: :nullify

    has_many :verdicts, dependent: :destroy

    has_many :memberships, class_name: 'Membership', inverse_of: :account, dependent: :destroy
    has_many :memberships_added, class_name: 'Membership', inverse_of: :added_by, dependent: :nullify
    has_many :memberships_admin_status_changed, class_name: 'Membership', inverse_of: :admin_status_changed_by, dependent: :nullify

    has_many :payments, dependent: :destroy

    # Timetable
    has_many :timetables, dependent: :nullify
    has_many :tactivities, class_name: 'Tactivity', inverse_of: :account, dependent: :destroy
    has_many :tactivities_scheduled, class_name: 'Tactivity', inverse_of: :scheduled_by, dependent: :nullify
    has_many :attendances, dependent: :destroy
    # Teams
    has_many :teams, dependent: :nullify
    has_many :teamships, dependent: :destroy
    has_many :read_receipts, dependent: :destroy
    has_many :voptions, dependent: :destroy
    has_many :votes, dependent: :destroy
    # Rotas
    has_many :rotas, dependent: :nullify
    has_many :shifts, dependent: :destroy
    # Options
    has_many :options, dependent: :nullify
    has_many :optionships, dependent: :destroy
    # Budget
    has_many :spends, dependent: :destroy
    # Inventory
    has_many :inventory_items_listed, class_name: 'InventoryItem', inverse_of: :account, dependent: :nullify
    has_many :inventory_items_provided, class_name: 'InventoryItem', inverse_of: :responsible, dependent: :nullify
    # Follows
    has_many :follows_as_follower, class_name: 'Follow', inverse_of: :follower, dependent: :destroy
    has_many :follows_as_followee, class_name: 'Follow', inverse_of: :followee, dependent: :destroy

    # Messages
    has_many :messages_as_messenger, class_name: 'Message', inverse_of: :messenger, dependent: :destroy
    has_many :messages_as_messengee, class_name: 'Message', inverse_of: :messengee, dependent: :destroy

    # MessageReceipts
    has_many :message_receipts_as_messenger, class_name: 'MessageReceipt', inverse_of: :messenger, dependent: :destroy
    has_many :message_receipts_as_messengee, class_name: 'MessageReceipt', inverse_of: :messengee, dependent: :destroy

    has_many :photos, dependent: :destroy

    has_many :private_sessions, dependent: :destroy
    has_many :private_session_vouches, dependent: :destroy

    has_many :notifications_as_notifiable, as: :notifiable, dependent: :destroy, class_name: 'Notification', inverse_of: :notifiable
    has_many :notifications_as_circle, as: :circle, dependent: :destroy, class_name: 'Notification', inverse_of: :circle

    has_many :posts_as_creator, class_name: 'Post', inverse_of: :account, dependent: :destroy
    has_many :subscriptions_as_creator, class_name: 'Subscription', inverse_of: :account, dependent: :destroy
    has_many :comments_as_creator, class_name: 'Comment', inverse_of: :account, dependent: :destroy
    has_many :comment_reactions_as_creator, class_name: 'CommentReaction', inverse_of: :account, dependent: :destroy

    has_many :orders, class_name: 'Order', inverse_of: :account, dependent: :nullify
    has_many :orders_as_revenue_sharer, class_name: 'Order', inverse_of: :revenue_sharer, dependent: :nullify
    has_many :orders_as_affiliate, class_name: 'Order', as: :affiliate, dependent: :nullify

    has_many :tickets, dependent: :nullify
    has_many :donations, dependent: :nullify

    has_many :discount_codes, dependent: :nullify

    has_many :provider_links, dependent: :destroy
    accepts_nested_attributes_for :provider_links, reject_if: :reject_provider_link_nested_attributes?

    has_many_through :activities_following, class_name: 'Activity', through: :activityships
    has_many_through :local_groups_following, class_name: 'LocalGroup', through: :local_groupships
    has_many_through :followers, class_name: 'Account', through: :follows_as_followee, foreign_key: :follower_id

    with_options class_name: 'Account', through: :follows_as_follower, foreign_key: :followee_id do
      has_many_through :following_starred, conditions: { starred: true }
      has_many_through :following
      has_many_through :network
    end

    with_options class_name: 'Organisation', through: :organisationships do
      has_many_through :organisations_following
      has_many_through :organisations_monthly_donor, conditions: { :monthly_donation_method.ne => nil }
    end
  end

  def reject_provider_link_nested_attributes?(attributes)
    return false if attributes[:id].blank?

    !provider_links.and(id: attributes[:id]).exists?
  end

  def event_feedbacks_as_facilitator
    EventFeedback.and(:event_id.in => event_facilitations.pluck(:event_id))
  end

  # The feedback the facilitator's public feedback list shows: removed feedback too (it reads Removed), but none from
  # secret events
  def public_event_feedbacks_as_facilitator
    EventFeedback.unscoped.and(:event_id.in => Event.and(:id.in => event_facilitations.pluck(:event_id)).publicly_visible.pluck(:id))
  end

  # Facilitator feedback from the last year with answers, which /event_feedbacks/report shows them
  def recent_event_feedbacks_as_facilitator
    event_feedbacks_as_facilitator.and(:created_at.gte => 1.year.ago, :answers.ne => nil)
  end

  # What their profile lists of what they're in, leaving out what they've hidden
  def shown_organisations
    Organisation.and(:id.in => organisationships.and(hide_membership: false).pluck(:organisation_id))
  end

  def shown_local_groups
    LocalGroup.and(:id.in => local_groupships.and(hide_membership: false).pluck(:local_group_id))
  end

  def shown_activities
    Activity.and(:id.in => activityships.and(hide_membership: false).pluck(:activity_id))
  end

  # The listed, non-secret gatherings they're a member of
  def listed_gatherings
    Gathering.and(:id.in => memberships.pluck(:gathering_id)).and(listed: true).and(:privacy.ne => 'secret')
  end

  # Upcoming public events they or the people they've starred facilitate, for their profile
  def upcoming_events_featuring
    Event.and(:id.in => EventFacilitation.and(:account_id.in => [id] + following_starred.pluck(:id)).pluck(:event_id)).live.publicly_visible.future
  end

  # Past events they had a ticket to, and past events they facilitated
  def past_events_attended
    Event.past.and(:id.in => tickets.complete.pluck(:event_id))
  end

  def past_events_facilitated
    Event.past.and(:id.in => event_facilitations.pluck(:event_id))
  end

  def follows?(account)
    Follow.and(follower: self, followee: account).exists?
  end

  # Their stars on the events given, by event id
  def event_stars_by_event(events)
    event_stars.and(:event_id.in => events.map(&:id)).index_by(&:event_id)
  end

  def event_drafts
    drafts.and(model: 'Event')
  end

  # The organisations they follow, and the one given if it's saved, for the nav's menu, A to Z
  def nav_organisations(organisation = nil)
    Organisation.and(:id.in => organisationships.pluck(:organisation_id) + (organisation&.persisted? ? [organisation.id] : [])).sort_by(&:name)
  end

  # The organisations with an image they show they follow or are an admin of, for the home page's carousel
  def carousel_organisations
    Organisation.and(:id.in => organisationships.shown.pluck(:organisation_id) + organisationships.as_admin.pluck(:organisation_id)).and(:image_uid.ne => nil)
  end

  # Whether they're an admin of a gathering other than this one
  def admin_of_another_gathering?(gathering)
    memberships.as_admin.and(:gathering_id.ne => gathering.id).exists?
  end

  # The other members of the gatherings they're in
  def fellow_member_ids
    Membership.and(:gathering_id.in => memberships.pluck(:gathering_id), :account_id.ne => id).pluck(:account_id).uniq
  end

  def network_notifications
    # Use cached IDs if available and valid, otherwise refresh cache
    cache = account_notification_cache || begin
      create_account_notification_cache
    rescue Mongo::Error::OperationFailure => e # protect against race condition
      raise unless e.code == 11_000

      AccountNotificationCache.find_by(account_id: id)
    end
    unless cache.cache_valid?
      cache.refresh!
      cache.reload
    end

    Notification.and('$or' => [
      { :circle_type => 'Gathering', :circle_id.in => cache.gathering_ids },
      { :circle_type => 'Account', :circle_id.in => cache.account_ids },
      { :circle_type => 'Activity', :circle_id.in => cache.activity_ids },
      { :circle_type => 'LocalGroup', :circle_id.in => cache.local_group_ids },
      { :circle_type => 'Organisation', :circle_id.in => cache.organisations_ids }
    ])
  end

  def messages
    Message.and('$or' => [{ messenger: self }, { messengee: self }])
  end

  def conversations(limit: nil)
    pipeline = [
      { '$match' => { '$or' => [{ 'messenger_id' => id }, { 'messengee_id' => id }] } },
      { '$addFields' => {
        'other_id' => {
          '$cond' => [{ '$eq' => ['$messenger_id', id] }, '$messengee_id', '$messenger_id']
        }
      } },
      { '$match' => { 'other_id' => { '$ne' => nil } } },
      { '$sort' => { 'created_at' => -1 } },
      { '$group' => { '_id' => '$other_id', 'id' => { '$first' => '$_id' }, 'created_at' => { '$first' => '$created_at' } } },
      { '$lookup' => {
        'from' => Account.collection.name,
        'localField' => '_id',
        'foreignField' => '_id',
        'as' => 'other'
      } },
      { '$match' => { 'other' => { '$ne' => [] } } },
      { '$sort' => { 'created_at' => -1 } }
    ]
    pipeline << { '$limit' => limit } if limit

    ids = Message.collection.aggregate(pipeline).map { |doc| doc['id'] }
    return [] if ids.empty?

    by_id = Message.and(:id.in => ids).includes(:messenger, :messengee).index_by { |message| message.id.to_s }
    ids.filter_map do |message_id|
      message = by_id[message_id.to_s]
      next unless message && message.other_party(self)

      message
    end
  end

  def my_event_ids_without_stars
    tickets.complete.pluck(:event_id) +
      event_facilitations.pluck(:event_id) +
      events_coordinating_ids +
      events_revenue_sharing_ids +
      events_organising_ids
  end

  def my_events_without_stars
    Event.and(has_organisation: true).and(:id.in => my_event_ids_without_stars)
  end

  def my_events
    Event.and(has_organisation: true).and(:id.in =>
        my_event_ids_without_stars +
        event_stars.pluck(:event_id))
  end

  def starred_events
    Event.and(has_organisation: true).and(:id.in => event_stars.pluck(:event_id))
  end

  def upcoming_events
    my_events.and(evergreen: false).future
  end

  def upcoming_events_without_stars
    my_events_without_stars.and(evergreen: false).future
  end

  def upcoming_starred_events
    starred_events.and(evergreen: false).future
  end

  def previous_events_without_stars
    my_events_without_stars.and(evergreen: false).past
  end

  def organisations_for_creating_events
    org_ids = organisations.pluck(:id)
    org_ids += organisationships.and('$or' => [{ admin: true }, { event_manager: true }]).pluck(:organisation_id)
    activity_ids = activityships.and(admin: true).pluck(:activity_id)
    org_ids += activity_ids.empty? ? [] : Activity.and(:id.in => activity_ids).pluck(:organisation_id)
    local_group_ids = local_groupships.and(admin: true).pluck(:local_group_id)
    org_ids += local_group_ids.empty? ? [] : LocalGroup.and(:id.in => local_group_ids).pluck(:organisation_id)
    Organisation.and(:id.in => org_ids.uniq).order('name asc')
  end

  def associate_with_organisation!(organisation, options = {})
    organisation.organisationships.create(
      account: self,
      skip_welcome: options[:skip_welcome]
    )
    organisationship = organisation.organisationships.find_by(account: self)
    organisationship.set_unsubscribed!(false)
    organisationship
  end

  def associate_with_activity!(activity, force: false)
    activity.organisation.organisationships.find_or_create_by(account: self).set_unsubscribed!(false)
    resubscribe_to_activity!(activity, force: force)
  end

  # Only open activities can be joined without an admin
  def resubscribe_to_activity!(activity, force: false)
    activityship = activity.activityships.find_by(account: self)
    activityship ||= activity.activityships.create(account: self) if force || activity.privacy == 'open'
    activityship&.set(unsubscribed: false)
  end

  def associate_with_local_group!(local_group)
    local_group.organisation.organisationships.find_or_create_by(account: self).set_unsubscribed!(false)
    local_group.local_groupships.find_or_create_by(account: self).set(unsubscribed: false)
  end

  def associate_with_event!(event)
    event.organisation.organisationships.find_or_create_by(account: self).set_unsubscribed!(false)
    resubscribe_to_activity!(event.activity) if event.activity
    event.local_group.local_groupships.find_or_create_by(account: self).set(unsubscribed: false) if event.local_group
  end
end
