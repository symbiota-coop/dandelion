class Notification
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  belongs_to_without_parent_validation :circle, polymorphic: true
  belongs_to_without_parent_validation :notifiable, polymorphic: true

  field :type, type: String

  def self.circle_types
    %w[Account Gathering Activity LocalGroup Organisation]
  end

  def self.notifiable_types
    %w[Gathering Mapplication Membership Teamship Spend Account Tactivity Shift Attendance Team Option Rota Timetable Comment CommentReaction Payment InventoryItem Event Organisation Order EventFeedback]
  end

  def circle_url
    case circle
    when Gathering
      "#{ENV['BASE_URI']}/g/#{circle.slug}"
    when Account
      "#{ENV['BASE_URI']}/u/#{circle.username}"
    when Activity, LocalGroup
      "#{ENV['BASE_URI']}#{circle.path}"
    when Organisation
      "#{ENV['BASE_URI']}/o/#{circle.slug}"
    end
  end

  validates_presence_of :type

  before_validation do
    errors.add(:type, I18n.t('models.notification.type_not_found')) unless Notification.types.include?(type)
  end

  def self.types
    %w[created_gathering applied joined_gathering created_team created_timetable created_tactivity created_rota created_option created_spend created_profile updated_profile joined_team signed_up_to_a_shift interested_in_tactivity scheduled_tactivity unscheduled_tactivity made_admin unadmined commented reacted_to_a_comment left_gathering created_payment created_inventory_item mapplication_removed created_event updated_event created_organisation created_order left_feedback starred_event]
  end

  def self.mailable_types
    %w[created_gathering created_team created_timetable created_rota created_spend]
  end

  after_create :send_email
  def send_email
    return unless Notification.mailable_types.include?(type)

    Mailer.deliver(
      :notification,
      to: circle.discussers.map { |account| account.mail_recipient(unsubscribe_tokens_for(account)) },
      subject: "[#{circle.name}] #{Nokogiri::HTML(sentence).text}",
      locals: { notification: self, circle: circle }
    )
  end
  handle_asynchronously :send_email

  # A gathering's emails link to unsubscribe account from it (emails/notification)
  def unsubscribe_tokens_for(account)
    circle.is_a?(Gathering) ? { 'gathering_unsubscribe_token' => account.unsubscribe_token_for(circle) } : {}
  end

  def sentence # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity -- came in over the limit: split it rather than add to it
    case type.to_sym
    when :created_gathering
      gathering = notifiable
      I18n.t('models.notification.created_gathering', account_name: strong_text(gathering.account.name))
    when :applied
      mapplication = notifiable
      I18n.t('models.notification.applied', account_name: strong_text(mapplication.account.name))
    when :joined_gathering
      membership = notifiable
      mapplication = membership.mapplication
      if mapplication
        if mapplication.processed_by
          I18n.t('models.notification.joined_gathering_accepted_by', account_name: strong_text(membership.account.name), processed_by_name: strong_text(mapplication.processed_by.name))
        else
          I18n.t('models.notification.joined_gathering_accepted', account_name: strong_text(membership.account.name))
        end
      elsif membership.added_by
        I18n.t('models.notification.joined_gathering_added_by', account_name: strong_text(membership.account.name), added_by_name: safe_text(membership.added_by.name))
      else
        I18n.t('models.notification.joined_gathering_joined', account_name: strong_text(membership.account.name))
      end
    when :joined_team
      teamship = notifiable
      I18n.t('models.notification.joined_team', account_name: strong_text(teamship.account.name), team_name: strong_text(teamship.team.name))
    when :created_spend
      spend = notifiable
      amount = Money.new(spend.amount * 100, spend.gathering.currency).format(no_cents_if_whole: true)
      I18n.t('models.notification.created_spend', account_name: strong_text(spend.account.name), amount: safe_text(amount), spend_item: strong_text(spend.item))
    when :created_profile
      account = notifiable
      I18n.t('models.notification.created_profile', account_name: strong_text(account.name))
    when :updated_profile
      account = notifiable
      I18n.t('models.notification.updated_profile', account_name: strong_text(account.name), account_pronoun: safe_text(account.pronoun))
    when :created_tactivity
      tactivity = notifiable
      I18n.t('models.notification.created_tactivity', account_name: strong_text(tactivity.account.name), tactivity_name: strong_text(tactivity.name), timetable_name: strong_text(tactivity.timetable.name))
    when :signed_up_to_a_shift
      shift = notifiable
      I18n.t('models.notification.signed_up_to_a_shift', account_name: strong_text(shift.account.name), rota_name: strong_text(shift.rota.name))
    when :interested_in_tactivity
      attendance = notifiable
      I18n.t('models.notification.interested_in_tactivity', account_name: strong_text(attendance.account.name), tactivity_name: strong_text(attendance.tactivity.name))
    when :created_team
      team = notifiable
      I18n.t('models.notification.created_team', account_name: strong_text(team.account.name), team_name: strong_text(team.name))
    when :created_option
      option = notifiable
      I18n.t('models.notification.created_option', account_name: strong_text(option.account.name), option_name: strong_text(option.name))
    when :created_rota
      rota = notifiable
      I18n.t('models.notification.created_rota', account_name: strong_text(rota.account.name), rota_name: strong_text(rota.name))
    when :scheduled_tactivity
      tactivity = notifiable
      if tactivity.scheduled_by
        I18n.t('models.notification.scheduled_tactivity', scheduled_by_name: strong_text(tactivity.scheduled_by.name), tactivity_name: strong_text(tactivity.name))
      else
        I18n.t('models.notification.scheduled_tactivity_anonymous', tactivity_name: strong_text(tactivity.name))
      end
    when :unscheduled_tactivity
      tactivity = notifiable
      if tactivity.scheduled_by
        I18n.t('models.notification.unscheduled_tactivity', scheduled_by_name: strong_text(tactivity.scheduled_by.name), tactivity_name: strong_text(tactivity.name))
      else
        I18n.t('models.notification.unscheduled_tactivity_anonymous', tactivity_name: strong_text(tactivity.name))
      end
    when :made_admin
      membership = notifiable
      I18n.t('models.notification.made_admin', account_name: strong_text(membership.account.name), admin_status_changed_by_name: strong_text(membership.admin_status_changed_by.name))
    when :unadmined
      membership = notifiable
      I18n.t('models.notification.unadmined', account_name: strong_text(membership.account.name), admin_status_changed_by_name: strong_text(membership.admin_status_changed_by.name))
    when :created_timetable
      timetable = notifiable
      I18n.t('models.notification.created_timetable', account_name: strong_text(timetable.account.name), timetable_name: strong_text(timetable.name))
    when :commented
      comment = notifiable
      if comment.commentable.is_a?(Mapplication)
        I18n.t('models.notification.commented_on_application', account_name: strong_text(comment.account.name), application_owner_name: strong_text(comment.commentable.account.name))
      elsif comment.first_in_post?
        I18n.t('models.notification.commented_started_thread', account_name: strong_text(comment.account.name), post_subject: strong_text("#{comment.commentable.name}/#{comment.post.subject}"))
      else
        I18n.t('models.notification.commented_replied', account_name: strong_text(comment.account.name), post_subject: strong_text("#{comment.commentable.name}/#{comment.post.subject}"))
      end
    when :reacted_to_a_comment
      comment_reaction = notifiable
      reaction = comment_reaction.body == '💚' ? '<i class="text-primary bi bi-heart-fill"></i>' : safe_text(comment_reaction.body)
      I18n.t('models.notification.reacted_to_a_comment', account_name: strong_text(comment_reaction.account.name), reaction: reaction, commenter_name: strong_text("#{comment_reaction.comment.account.name}'s"), post_subject: strong_text("#{comment_reaction.commentable.name}/#{comment_reaction.comment.post.subject}"))
    when :left_gathering
      account = notifiable
      I18n.t('models.notification.left_gathering', account_name: strong_text(account.name))
    when :created_payment
      payment = notifiable
      amount = Money.new(payment.amount * 100, payment.currency).format(no_cents_if_whole: true)
      I18n.t('models.notification.created_payment', account_name: strong_text(payment.account.name), amount: safe_text(amount))
    when :created_inventory_item
      inventory_item = notifiable
      if inventory_item.account
        I18n.t('models.notification.created_inventory_item', account_name: strong_text(inventory_item.account.name), inventory_item_name: strong_text(inventory_item.name))
      else
        I18n.t('models.notification.created_inventory_item_anonymous', inventory_item_name: strong_text(inventory_item.name))
      end
    when :mapplication_removed
      account = notifiable
      I18n.t('models.notification.mapplication_removed', account_name: strong_text(account.name))
    when :created_event, :updated_event
      event = notifiable
      created = type.to_sym == :created_event
      when_suffix = event.evergreen? ? nil : event.concise_when_details(nil)
      if when_suffix
        I18n.t(created ? 'models.notification.created_event_with_when' : 'models.notification.updated_event_with_when', organisation_name: strong_text(event.organisation.name), event_name: strong_text(event.name), when: safe_text(when_suffix))
      else
        I18n.t(created ? 'models.notification.created_event' : 'models.notification.updated_event', organisation_name: strong_text(event.organisation.name), event_name: strong_text(event.name))
      end
    when :created_organisation
      organisation = notifiable
      if organisation.account
        I18n.t('models.notification.created_organisation', account_name: strong_text(organisation.account.name), organisation_name: strong_text(organisation.name))
      else
        I18n.t('models.notification.created_organisation_anonymous', organisation_name: strong_text(organisation.name))
      end
    when :created_order
      order = notifiable
      I18n.t('models.notification.created_order', account_name: strong_text(order.account.name), event_name: strong_text(order.event.name))
    when :left_feedback
      event_feedback = notifiable
      if event_feedback.event
        I18n.t('models.notification.left_feedback', account_name: strong_text(event_feedback.account.name), event_name: strong_text(event_feedback.event.name))
      else
        I18n.t('models.notification.left_feedback_no_event', account_name: strong_text(event_feedback.account.name))
      end
    when :starred_event
      account = circle
      event = notifiable
      I18n.t('models.notification.starred_event', account_name: strong_text(account.name), event_name: strong_text(event.name))
    end.html_safe
  end

  def link # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity -- came in over the limit: split it rather than add to it
    case type.to_sym
    when :created_gathering
      [I18n.t('models.notification.link_view_gathering'), "#{ENV['BASE_URI']}/g/#{circle.slug}"]
    when :applied, :mapplication_removed
      [I18n.t('models.notification.link_view_applications'), "#{ENV['BASE_URI']}/g/#{circle.slug}/applications"]
    when :joined_gathering, :made_admin, :unadmined, :left_gathering
      [I18n.t('models.notification.link_view_members'), "#{ENV['BASE_URI']}/g/#{circle.slug}/members"]
    when :joined_team
      [I18n.t('models.notification.link_view_team'), "#{ENV['BASE_URI']}/g/#{circle.slug}/teams/#{notifiable.team_id}"]
    when :created_spend, :created_payment
      [I18n.t('models.notification.link_view_budget'), "#{ENV['BASE_URI']}/g/#{circle.slug}/budget"]
    when :created_profile, :updated_profile
      [I18n.t('models.notification.link_view_profile'), "#{ENV['BASE_URI']}/u/#{notifiable.username}"]
    when :created_tactivity, :scheduled_tactivity, :unscheduled_tactivity
      [I18n.t('models.notification.link_view_activity'), "#{ENV['BASE_URI']}/g/#{circle.slug}/tactivities/#{notifiable.id}"]
    when :signed_up_to_a_shift
      [I18n.t('models.notification.link_view_rotas'), "#{ENV['BASE_URI']}/g/#{circle.slug}/rotas"]
    when :interested_in_tactivity
      [I18n.t('models.notification.link_view_activity'), "#{ENV['BASE_URI']}/g/#{circle.slug}/tactivities/#{notifiable.tactivity_id}"]
    when :created_team
      [I18n.t('models.notification.link_view_team'), "#{ENV['BASE_URI']}/g/#{circle.slug}/teams/#{notifiable.id}"]
    when :created_option
      [I18n.t('models.notification.link_view_options'), "#{ENV['BASE_URI']}/g/#{circle.slug}/options"]
    when :created_rota
      [I18n.t('models.notification.link_view_rotas'), "#{ENV['BASE_URI']}/g/#{circle.slug}/rotas/#{notifiable.id}"]
    when :created_timetable
      [I18n.t('models.notification.link_view_timetable'), "#{ENV['BASE_URI']}/g/#{circle.slug}/timetables/#{notifiable.id}"]
    when :commented, :reacted_to_a_comment
      [I18n.t('models.notification.link_view_post'), notifiable.post.url]
    when :created_inventory_item
      [I18n.t('models.notification.link_view_inventory'), "#{ENV['BASE_URI']}/g/#{circle.slug}/inventory"]
    when :created_event, :updated_event, :starred_event
      [I18n.t('models.notification.link_view_event'), "#{ENV['BASE_URI']}/e/#{notifiable.slug}"]
    when :created_organisation
      [I18n.t('models.notification.link_view_organisation'), "#{ENV['BASE_URI']}/o/#{notifiable.slug}"]
    when :created_order
      [I18n.t('models.notification.link_view_event'), "#{ENV['BASE_URI']}/e/#{notifiable.event.slug}"]
    when :left_feedback
      # Feedback can outlive its event
      if (event = notifiable.event)
        [I18n.t('models.notification.link_view_event'), "#{ENV['BASE_URI']}/e/#{event.slug}"]
      else
        [I18n.t('models.notification.link_view_profile'), "#{ENV['BASE_URI']}/u/#{notifiable.account.username}"]
      end
    end
  end

  def icon # rubocop:disable Metrics/CyclomaticComplexity -- came in over the limit: split it rather than add to it
    case type.to_sym
    when :created_gathering, :joined_team, :created_team
      'bi-people-fill'
    when :applied, :mapplication_removed
      'bi-file-text'
    when :joined_gathering
      'bi-person-fill-add'
    when :created_spend, :created_payment
      'bi-cash-coin'
    when :created_profile, :updated_profile
      'bi-person-fill'
    when :created_tactivity
      'bi-easel'
    when :signed_up_to_a_shift
      'bi-hand-index'
    when :interested_in_tactivity, :reacted_to_a_comment
      'bi-hand-thumbs-up'
    when :created_option
      'bi-check-lg'
    when :created_rota, :created_timetable
      'bi-table'
    when :scheduled_tactivity, :created_event
      'bi-calendar-plus'
    when :unscheduled_tactivity
      'bi-calendar-minus'
    when :made_admin
      'bi-key-fill'
    when :unadmined
      'bi-key'
    when :commented
      'bi-chat-left-text'
    when :left_gathering
      'bi-box-arrow-right'
    when :created_inventory_item
      'bi-wrench'
    when :updated_event
      'bi-calendar-event'
    when :created_organisation
      'bi-flag-fill'
    when :created_order
      'bi-ticket-detailed-fill'
    when :left_feedback
      'bi-chat-left-quote'
    when :starred_event
      'bi-star'
    end
  end

  private

  def safe_text(text)
    ERB::Util.html_escape(text.to_s)
  end

  def strong_text(text)
    "<strong>#{ERB::Util.html_escape(text.to_s)}</strong>"
  end
end
