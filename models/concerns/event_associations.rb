module EventAssociations
  extend ActiveSupport::Concern

  included do
    belongs_to_without_parent_validation :account, inverse_of: :events
    belongs_to_without_parent_validation :organisation
    belongs_to_without_parent_validation :activity, class_name: 'Activity', inverse_of: :events, optional: true
    belongs_to_without_parent_validation :feedback_activity, class_name: 'Activity', inverse_of: :events_as_feedback_activity, optional: true
    belongs_to_without_parent_validation :local_group, optional: true
    belongs_to_without_parent_validation :coordinator, class_name: 'Account', inverse_of: :events_coordinating, optional: true
    belongs_to_without_parent_validation :revenue_sharer, class_name: 'Account', inverse_of: :events_revenue_sharing, optional: true
    belongs_to_without_parent_validation :organiser, class_name: 'Account', inverse_of: :events_organising, optional: true
    belongs_to_without_parent_validation :last_saved_by, class_name: 'Account', inverse_of: :events_last_saver, optional: true
    belongs_to_without_parent_validation :gathering, optional: true
    belongs_to_without_parent_validation :duplicated_from, class_name: 'Event', inverse_of: nil, optional: true

    has_many :fragments, dependent: :destroy

    has_many :stripe_charges

    has_many :rpayments, dependent: :destroy
    has_many :event_boosts, dependent: :destroy
    has_many :event_boost_impressions, dependent: :destroy

    has_many :posts, as: :commentable, dependent: :destroy
    has_many :subscriptions, as: :commentable, dependent: :destroy
    has_many :comments, as: :commentable, dependent: :destroy
    has_many :comment_reactions, as: :commentable, dependent: :destroy

    has_many :event_sessions, dependent: :destroy

    has_many :account_contributions, dependent: :nullify

    has_many :cohostships, dependent: :destroy

    has_many :pmails_as_mailable, class_name: 'Pmail', as: :mailable, dependent: :destroy
    has_many :pmails_as_exclusion, class_name: 'Pmail', inverse_of: :event, dependent: :nullify

    has_many :discount_codes, class_name: 'DiscountCode', as: :codeable, dependent: :destroy

    has_many :notifications, as: :notifiable, dependent: :destroy

    has_many :ticket_types, dependent: :destroy
    accepts_nested_attributes_for :ticket_types, allow_destroy: true, reject_if: :reject_ticket_type_nested_attributes?

    has_many :ticket_groups, dependent: :destroy
    accepts_nested_attributes_for :ticket_groups, allow_destroy: true, reject_if: :reject_ticket_group_nested_attributes?

    has_many :tickets, dependent: :destroy
    has_many :donations, dependent: :nullify
    has_many :orders, dependent: :destroy
    has_many :waitships, dependent: :destroy

    has_many :event_feedbacks, dependent: :destroy
    has_many :event_facilitations, dependent: :destroy

    has_many :event_tagships, dependent: :destroy
    has_many :event_stars, dependent: :destroy

    has_many_through :cohosts, class_name: 'Organisation', through: :cohostships
    has_many_through :event_tags, through: :event_tagships

    with_options class_name: 'Account' do
      has_many_through :starrers, through: :event_stars
      has_many_through :waiters, through: :waitships
      has_many_through :event_facilitators, through: :event_facilitations
      has_many_through :attendees, through: :tickets, conditions: { payment_completed: true }
    end
  end

  def reject_ticket_type_nested_attributes?(attributes)
    return true if attributes[:id].blank? && %w[name description price quantity].all? { |f| attributes[f].nil? }
    return false if attributes[:id].blank?
    return false if ticket_types.and(id: attributes[:id]).exists?

    true
  end

  def reject_ticket_group_nested_attributes?(attributes)
    return true if attributes[:id].blank? && %w[name capacity].all? { |f| attributes[f].nil? }
    return false if attributes[:id].blank?
    return false if ticket_groups.and(id: attributes[:id]).exists?

    true
  end

  def organisationship_for_discount(account)
    organisationship = nil
    if account
      organisation_and_cohosts.each do |organisation|
        next unless (o = organisation.organisationships.find_by(account: account))

        organisationship = o if o.monthly_donor? && o.monthly_donor_discount > 0 && (!organisationship || o.monthly_donor_discount > organisationship.monthly_donor_discount)
      end
    end
    organisationship
  end

  # The percentage a monthly donor's order takes off, unless the event has no discounts. Orders take it unless their
  # discount code takes a percentage off (Order, Quote)
  def monthly_donor_discount(account)
    return if no_discounts

    organisationship_for_discount(account)&.monthly_donor_discount
  end

  def revenue_sharer_organisationship
    organisation.organisationships.find_by(:account => revenue_sharer, :stripe_connect_json.ne => nil) if organisation && revenue_sharer
  end

  def circle
    organisation
  end

  def all_discount_codes
    DiscountCode.and(:id.in =>
      discount_codes.pluck(:id) +
      (organisation ? organisation.discount_codes.pluck(:id) : []) +
      (activity ? activity.discount_codes.pluck(:id) : []) +
      (local_group ? local_group.discount_codes.pluck(:id) : []))
  end

  # The discount code a buyer entered, as the checkout form applies it: [discount_code, nil], or [nil, :invalid] or
  # [nil, :used_up]
  def checkout_discount_code(code)
    discount_code = all_discount_codes.find_by(code: code.to_s.strip.upcase)
    return [nil, :invalid] unless discount_code
    return [nil, :used_up] if discount_code.exhausted?

    [discount_code, nil]
  end

  # A hidden ticket type, from the ticket_type_id in its secret link (its public_id)
  def secret_ticket_type(public_id)
    return unless public_id

    ticket_type = ticket_types.find_by(token: public_id.to_s) || ticket_types.find(public_id.to_s)
    ticket_type if ticket_type&.hidden && ticket_type.public_id == public_id.to_s
  end

  # Without the organisation once it's deleted (the event is kept, without one), so a checkout form opened before still
  # gets as far as being refused (Event#booking_restriction)
  def organisation_and_cohosts
    [organisation].compact + cohosts
  end

  # The event's discussion is one chat in one post, made with its first comment
  def discussion_post
    posts.first
  end

  # The post is the event creator's rather than the first commenter's, as deleting an account destroys its posts.
  # The unique index posts.commentable_id_1_event_unique keeps it to one post: when two first comments
  # come at once, the second's insert fails and it takes the first's post
  def discussion_post!(commenter)
    discussion_post || posts.create!(account: account || commenter)
  rescue Mongo::Error::OperationFailure => e
    raise unless e.code == 11_000

    discussion_post
  end

  def discussers
    Account.and(:id.in =>
        [account&.id, revenue_sharer&.id, coordinator&.id].compact +
        event_facilitator_ids)
  end

  def subscribed_members
    Account.and(:id.in =>
        [account&.id, revenue_sharer&.id, coordinator&.id].compact +
        event_facilitator_ids +
        attendee_ids)
  end

  def accounts_receiving_feedback
    a = [account, revenue_sharer, coordinator].compact
    a += event_facilitators
    a += organisation.admins_receiving_feedback if organisation
    a += activity.admins_receiving_feedback if activity
    a += local_group.admins_receiving_feedback if local_group
    a.uniq
  end

  # A secret event's feedback is left out of public feedback lists (public_event_feedbacks), so when an event becomes
  # secret, remove the left_feedback notifications made while it was public, which name the event in the reviewer's
  # followers' feeds
  def destroy_feedback_notifications
    Notification.and(notifiable_type: 'EventFeedback', :notifiable_id.in => EventFeedback.unscoped.and(event_id: id).pluck(:id)).destroy_all
  end

  def ticket_type_waitships
    TicketTypeWaitship.and(:ticket_type_id.in => ticket_type_ids)
  end

  # Their feedback on this event of the accounts given, by account id
  def event_feedbacks_by_account(account_ids)
    event_feedbacks.and(:account_id.in => account_ids).index_by(&:account_id)
  end

  # Messages sent about the event, newest first
  def sent_pmails
    pmails_as_mailable.and(:sent_at.ne => nil).order('sent_at desc')
  end

  # The organisation's other upcoming public events with this one's name
  def future_events_with_same_name
    organisation.events_including_cohosted.live.publicly_visible.future.other_than(self).and(name: name)
  end

  # The organisation's other upcoming public dates of this event, at other times: those its match phrase finds, or
  # with its name and location
  def other_dates
    scope = organisation.events_including_cohosted.live.publicly_visible.future
    if match_phrase
      scope.and(:id.in => Event.search(match_phrase, scope).pluck(:id), :start_time.ne => start_time)
    else
      scope.and(name: name, location: location, :start_time.ne => start_time)
    end
  end

  def contacts
    a = [account, revenue_sharer, coordinator].compact
    a += event_facilitators
    a.uniq
  end
end
