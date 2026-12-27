module OrganisationAssociations
  extend ActiveSupport::Concern

  included do
    belongs_to_without_parent_validation :account, inverse_of: :organisations, optional: true
    belongs_to_without_parent_validation :referrer, class_name: 'Account', inverse_of: :organisations_as_referrer, optional: true
    belongs_to_without_parent_validation :reward_claimer, class_name: 'Account', inverse_of: :organisations_as_reward_claimer, optional: true

    has_many :stripe_charges, dependent: :destroy
    has_many :stripe_transactions, dependent: :destroy

    has_many :discount_codes, class_name: 'DiscountCode', as: :codeable, dependent: :destroy

    has_many :organisation_edges_as_source, class_name: 'OrganisationEdge', inverse_of: :source, dependent: :destroy
    has_many :organisation_edges_as_sink, class_name: 'OrganisationEdge', inverse_of: :sink, dependent: :destroy

    has_many :notifications_as_notifiable, as: :notifiable, dependent: :destroy, class_name: 'Notification', inverse_of: :notifiable
    has_many :notifications_as_circle, as: :circle, dependent: :destroy, class_name: 'Notification', inverse_of: :circle

    # Not dependent: :nullify, which only clears organisation_id, without callbacks, leaving has_organisation true
    # (and the organisation in hosts_ids_cache), so the events stayed in live and an account's upcoming events
    has_many :events
    before_destroy :detach_events

    has_many :carousels, dependent: :destroy

    has_many :organisation_contributions, dependent: :destroy

    has_many :cohostships, dependent: :destroy
    has_many :activities, dependent: :destroy
    has_many :organisationships, dependent: :destroy
    has_many :pmails, dependent: :destroy

    has_many :attachments, dependent: :destroy
    has_many :local_groups, dependent: :destroy
    has_many :organisation_tiers, dependent: :destroy

    has_many :orders_as_referrer, class_name: 'Order', as: :referrer, dependent: :nullify

    with_options class_name: 'Account', through: :organisationships do
      has_many_through :admins, conditions: { admin: true }
      has_many_through :event_managers, conditions: { event_manager: true }
      has_many_through :admins_receiving_feedback, conditions: { admin: true, receive_feedback: true }
      has_many_through :revenue_sharers, conditions: { :stripe_connect_json.ne => nil }
      has_many_through :monthly_donors, conditions: { :monthly_donation_method.ne => nil }
      has_many_through :subscribed_monthly_donors, conditions: { :monthly_donation_method.ne => nil, unsubscribed: false }
      has_many_through :not_monthly_donors, conditions: { monthly_donation_method: nil }
      has_many_through :subscribed_not_monthly_donors, conditions: { monthly_donation_method: nil, unsubscribed: false }
    end
  end

  # The events' own callbacks don't run, so set what Event's before_validation would derive from organisation_id
  def detach_events
    events.update_all('$set' => { organisation_id: nil, has_organisation: false }, '$pull' => { hosts_ids_cache: id })
  end

  def subscribed_member_ids
    Account.and(subscribed_organisation_ids_cache: id).pluck(:id)
  end

  def subscribed_members
    Account.and(subscribed_organisation_ids_cache: id)
  end

  # Followers who get none of the organisation's mailings, nor its activities' or local groups': unsubscribed from
  # everything, or from the organisation. The followers lists' Subscribed to mailer filter leaves them out
  def mailer_unsubscribed_member_ids
    Account.and(organisation_ids_cache: id).and(:$or => [{ unsubscribed: true }, { unsubscribed_organisation_ids_cache: id }]).pluck(:id)
  end

  def news
    pmails.and(:recipient_kind.in => %w[everyone not_monthly_donors]).and(:sent_at.ne => nil).order('sent_at desc')
  end

  def cohosts
    Organisation.and(:id.in => events.pluck(:cohosts_ids_cache).flatten)
  end

  def cohosted_events
    Event.and(cohosts_ids_cache: id)
  end

  def events_including_cohosted
    Event.unscoped.and(hosts_ids_cache: id).and(deleted_at: nil)
  end

  def featured_events
    primary_host_featured_events = events.live.publicly_visible.future_current_evergreen.and(has_image: true).and(featured: true)

    featured_cohostship_event_ids = cohostships.and(featured: true).pluck(:event_id)
    cohost_featured_events = Event.live.publicly_visible.future_current_evergreen.and(has_image: true).and(:id.in => featured_cohostship_event_ids)

    Event.and(:id.in => primary_host_featured_events.pluck(:id) + cohost_featured_events.pluck(:id)).order('start_time asc').limit(20).reject(&:sold_out?)
  end

  def contributable_events
    events.live
  end

  def orders
    Order.and(:event_id.in => events.pluck(:id))
  end

  def event_feedbacks
    EventFeedback.and(:event_id.in => events_including_cohosted.pluck(:id))
  end

  # The feedback the organisation's public feedback list shows: removed feedback too (it reads Removed), but none from
  # secret events
  def public_event_feedbacks
    EventFeedback.unscoped.and(:event_id.in => events_including_cohosted.publicly_visible.pluck(:id))
  end

  def event_tags
    EventTag.and(:id.in => EventTagship.and(:event_id.in => events.pluck(:id)).pluck(:event_tag_id))
  end

  # The people and organisations that referred its orders, by name
  def order_referrers
    ids = orders.and(:referrer_id.ne => nil).pluck(:referrer_type, :referrer_id).uniq.group_by(&:first)
    ids.flat_map { |type, pairs| type.constantize.and(:id.in => pairs.map(&:last)).to_a }.sort_by { |referrer| referrer.name.downcase }
  end

  # Its activities and local groups the account given is an admin of
  def activities_admin_by(account)
    activities.and(:id.in => account.activityships.as_admin.pluck(:activity_id))
  end

  def local_groups_admin_by(account)
    local_groups.and(:id.in => account.local_groupships.as_admin.pluck(:local_group_id))
  end

  # The memberships of its activities and local groups of the accounts of the organisationships given, by account id,
  # for its followers list
  def activityships_by_account(organisationships)
    Activityship.includes(:activity).and(:account_id.in => organisationships.pluck(:account_id), :activity_id.in => activities.pluck(:id)).group_by(&:account_id)
  end

  def local_groupships_by_account(organisationships)
    LocalGroupship.includes(:local_group).and(:account_id.in => organisationships.pluck(:account_id), :local_group_id.in => local_groups.pluck(:id)).group_by(&:account_id)
  end

  # A message to its followers (not an event's) asked to be sent in the last month
  def recent_pmail
    pmails.and(:mailable_type.ne => 'Event', :requested_send_at.gte => 1.month.ago).first
  end

  def members
    Account.and(organisation_ids_cache: id)
  end

  def facilitators
    Account.and(:id.in =>
        EventFacilitation.and(:event_id.in => events.future.pluck(:id)).pluck(:account_id) +
        Activityship.and(:activity_id.in => activity_ids, :admin => true).pluck(:account_id))
  end
end
