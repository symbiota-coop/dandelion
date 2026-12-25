# Every type of notification, each with its icon, its sentence and its link ([text, url]). To add a type, add it here.
# The sentences and links are lambdas run on the notification when they're read, so their text is in the reader's language
module NotificationTypes
  extend ActiveSupport::Concern

  TYPES = {
    # Gatherings

    'created_gathering' => {
      icon: 'bi-people-fill',
      sentence: -> { I18n.t('models.notification.created_gathering', account_name: strong_text(notifiable.account.name)) },
      link: -> { [I18n.t('models.notification.link_view_gathering'), gathering_url] }
    },
    'applied' => {
      icon: 'bi-file-text',
      sentence: -> { I18n.t('models.notification.applied', account_name: strong_text(notifiable.account.name)) },
      link: -> { [I18n.t('models.notification.link_view_applications'), gathering_url('/applications')] }
    },
    'mapplication_removed' => {
      icon: 'bi-file-text',
      sentence: -> { I18n.t('models.notification.mapplication_removed', account_name: strong_text(notifiable.name)) },
      link: -> { [I18n.t('models.notification.link_view_applications'), gathering_url('/applications')] }
    },
    'joined_gathering' => {
      icon: 'bi-person-fill-add',
      sentence: lambda {
        account_name = strong_text(notifiable.account.name)
        if (mapplication = notifiable.mapplication)
          if mapplication.processed_by
            I18n.t('models.notification.joined_gathering_accepted_by', account_name: account_name, processed_by_name: strong_text(mapplication.processed_by.name))
          else
            I18n.t('models.notification.joined_gathering_accepted', account_name: account_name)
          end
        elsif notifiable.added_by
          I18n.t('models.notification.joined_gathering_added_by', account_name: account_name, added_by_name: safe_text(notifiable.added_by.name))
        else
          I18n.t('models.notification.joined_gathering_joined', account_name: account_name)
        end
      },
      link: -> { [I18n.t('models.notification.link_view_members'), gathering_url('/members')] }
    },
    'left_gathering' => {
      icon: 'bi-box-arrow-right',
      sentence: -> { I18n.t('models.notification.left_gathering', account_name: strong_text(notifiable.name)) },
      link: -> { [I18n.t('models.notification.link_view_members'), gathering_url('/members')] }
    },
    'made_admin' => {
      icon: 'bi-key-fill',
      sentence: -> { I18n.t('models.notification.made_admin', account_name: strong_text(notifiable.account.name), admin_status_changed_by_name: strong_text(notifiable.admin_status_changed_by.name)) },
      link: -> { [I18n.t('models.notification.link_view_members'), gathering_url('/members')] }
    },
    'unadmined' => {
      icon: 'bi-key',
      sentence: -> { I18n.t('models.notification.unadmined', account_name: strong_text(notifiable.account.name), admin_status_changed_by_name: strong_text(notifiable.admin_status_changed_by.name)) },
      link: -> { [I18n.t('models.notification.link_view_members'), gathering_url('/members')] }
    },
    'created_team' => {
      icon: 'bi-people-fill',
      sentence: -> { I18n.t('models.notification.created_team', account_name: strong_text(notifiable.account.name), team_name: strong_text(notifiable.name)) },
      link: -> { [I18n.t('models.notification.link_view_team'), gathering_url("/teams/#{notifiable.id}")] }
    },
    'joined_team' => {
      icon: 'bi-people-fill',
      sentence: -> { I18n.t('models.notification.joined_team', account_name: strong_text(notifiable.account.name), team_name: strong_text(notifiable.team.name)) },
      link: -> { [I18n.t('models.notification.link_view_team'), gathering_url("/teams/#{notifiable.team_id}")] }
    },
    'created_timetable' => {
      icon: 'bi-table',
      sentence: -> { I18n.t('models.notification.created_timetable', account_name: strong_text(notifiable.account.name), timetable_name: strong_text(notifiable.name)) },
      link: -> { [I18n.t('models.notification.link_view_timetable'), gathering_url("/timetables/#{notifiable.id}")] }
    },
    'created_tactivity' => {
      icon: 'bi-easel',
      sentence: -> { I18n.t('models.notification.created_tactivity', account_name: strong_text(notifiable.account.name), tactivity_name: strong_text(notifiable.name), timetable_name: strong_text(notifiable.timetable.name)) },
      link: -> { [I18n.t('models.notification.link_view_activity'), gathering_url("/tactivities/#{notifiable.id}")] }
    },
    'interested_in_tactivity' => {
      icon: 'bi-hand-thumbs-up',
      sentence: -> { I18n.t('models.notification.interested_in_tactivity', account_name: strong_text(notifiable.account.name), tactivity_name: strong_text(notifiable.tactivity.name)) },
      link: -> { [I18n.t('models.notification.link_view_activity'), gathering_url("/tactivities/#{notifiable.tactivity_id}")] }
    },
    'scheduled_tactivity' => {
      icon: 'bi-calendar-plus',
      sentence: lambda {
        if notifiable.scheduled_by
          I18n.t('models.notification.scheduled_tactivity', scheduled_by_name: strong_text(notifiable.scheduled_by.name), tactivity_name: strong_text(notifiable.name))
        else
          I18n.t('models.notification.scheduled_tactivity_anonymous', tactivity_name: strong_text(notifiable.name))
        end
      },
      link: -> { [I18n.t('models.notification.link_view_activity'), gathering_url("/tactivities/#{notifiable.id}")] }
    },
    'unscheduled_tactivity' => {
      icon: 'bi-calendar-minus',
      sentence: lambda {
        if notifiable.scheduled_by
          I18n.t('models.notification.unscheduled_tactivity', scheduled_by_name: strong_text(notifiable.scheduled_by.name), tactivity_name: strong_text(notifiable.name))
        else
          I18n.t('models.notification.unscheduled_tactivity_anonymous', tactivity_name: strong_text(notifiable.name))
        end
      },
      link: -> { [I18n.t('models.notification.link_view_activity'), gathering_url("/tactivities/#{notifiable.id}")] }
    },
    'created_rota' => {
      icon: 'bi-table',
      sentence: -> { I18n.t('models.notification.created_rota', account_name: strong_text(notifiable.account.name), rota_name: strong_text(notifiable.name)) },
      link: -> { [I18n.t('models.notification.link_view_rotas'), gathering_url("/rotas/#{notifiable.id}")] }
    },
    'signed_up_to_a_shift' => {
      icon: 'bi-hand-index',
      sentence: -> { I18n.t('models.notification.signed_up_to_a_shift', account_name: strong_text(notifiable.account.name), rota_name: strong_text(notifiable.rota.name)) },
      link: -> { [I18n.t('models.notification.link_view_rotas'), gathering_url('/rotas')] }
    },
    'created_option' => {
      icon: 'bi-check-lg',
      sentence: -> { I18n.t('models.notification.created_option', account_name: strong_text(notifiable.account.name), option_name: strong_text(notifiable.name)) },
      link: -> { [I18n.t('models.notification.link_view_options'), gathering_url('/options')] }
    },
    'created_spend' => {
      icon: 'bi-cash-coin',
      sentence: lambda {
        amount = Money.new(notifiable.amount * 100, notifiable.gathering.currency).format(no_cents_if_whole: true)
        I18n.t('models.notification.created_spend', account_name: strong_text(notifiable.account.name), amount: safe_text(amount), spend_item: strong_text(notifiable.item))
      },
      link: -> { [I18n.t('models.notification.link_view_budget'), gathering_url('/budget')] }
    },
    'created_payment' => {
      icon: 'bi-cash-coin',
      sentence: lambda {
        amount = Money.new(notifiable.amount * 100, notifiable.currency).format(no_cents_if_whole: true)
        I18n.t('models.notification.created_payment', account_name: strong_text(notifiable.account.name), amount: safe_text(amount))
      },
      link: -> { [I18n.t('models.notification.link_view_budget'), gathering_url('/budget')] }
    },
    'created_inventory_item' => {
      icon: 'bi-wrench',
      sentence: lambda {
        if notifiable.account
          I18n.t('models.notification.created_inventory_item', account_name: strong_text(notifiable.account.name), inventory_item_name: strong_text(notifiable.name))
        else
          I18n.t('models.notification.created_inventory_item_anonymous', inventory_item_name: strong_text(notifiable.name))
        end
      },
      link: -> { [I18n.t('models.notification.link_view_inventory'), gathering_url('/inventory')] }
    },

    # Comments

    'commented' => {
      icon: 'bi-chat-left-text',
      sentence: lambda {
        account_name = strong_text(notifiable.account.name)
        commentable = notifiable.commentable
        if commentable.is_a?(Mapplication)
          I18n.t('models.notification.commented_on_application', account_name: account_name, application_owner_name: strong_text(commentable.account.name))
        elsif notifiable.first_in_post?
          I18n.t('models.notification.commented_started_thread', account_name: account_name, post_subject: strong_text("#{commentable.name}/#{notifiable.post.subject}"))
        else
          I18n.t('models.notification.commented_replied', account_name: account_name, post_subject: strong_text("#{commentable.name}/#{notifiable.post.subject}"))
        end
      },
      link: -> { [I18n.t('models.notification.link_view_post'), notifiable.post.url] }
    },
    'reacted_to_a_comment' => {
      icon: 'bi-hand-thumbs-up',
      sentence: lambda {
        comment = notifiable.comment
        reaction = notifiable.body == '💚' ? '<i class="text-primary bi bi-heart-fill"></i>' : safe_text(notifiable.body)
        I18n.t('models.notification.reacted_to_a_comment', account_name: strong_text(notifiable.account.name), reaction: reaction, commenter_name: strong_text("#{comment.account.name}'s"), post_subject: strong_text("#{notifiable.commentable.name}/#{comment.post.subject}"))
      },
      link: -> { [I18n.t('models.notification.link_view_post'), notifiable.post.url] }
    },

    # Accounts, organisations and events

    'created_profile' => {
      icon: 'bi-person-fill',
      sentence: -> { I18n.t('models.notification.created_profile', account_name: strong_text(notifiable.name)) },
      link: -> { [I18n.t('models.notification.link_view_profile'), profile_url(notifiable)] }
    },
    'updated_profile' => {
      icon: 'bi-person-fill',
      sentence: -> { I18n.t('models.notification.updated_profile', account_name: strong_text(notifiable.name), account_pronoun: safe_text(notifiable.pronoun)) },
      link: -> { [I18n.t('models.notification.link_view_profile'), profile_url(notifiable)] }
    },
    'created_organisation' => {
      icon: 'bi-flag-fill',
      sentence: lambda {
        if notifiable.account
          I18n.t('models.notification.created_organisation', account_name: strong_text(notifiable.account.name), organisation_name: strong_text(notifiable.name))
        else
          I18n.t('models.notification.created_organisation_anonymous', organisation_name: strong_text(notifiable.name))
        end
      },
      link: -> { [I18n.t('models.notification.link_view_organisation'), notifiable.url] }
    },
    'created_event' => {
      icon: 'bi-calendar-plus',
      sentence: lambda {
        names = { organisation_name: strong_text(notifiable.organisation.name), event_name: strong_text(notifiable.name) }
        if (dates = event_dates)
          I18n.t('models.notification.created_event_with_when', **names, when: safe_text(dates))
        else
          I18n.t('models.notification.created_event', **names)
        end
      },
      link: -> { [I18n.t('models.notification.link_view_event'), notifiable.url] }
    },
    'updated_event' => {
      icon: 'bi-calendar-event',
      sentence: lambda {
        names = { organisation_name: strong_text(notifiable.organisation.name), event_name: strong_text(notifiable.name) }
        if (dates = event_dates)
          I18n.t('models.notification.updated_event_with_when', **names, when: safe_text(dates))
        else
          I18n.t('models.notification.updated_event', **names)
        end
      },
      link: -> { [I18n.t('models.notification.link_view_event'), notifiable.url] }
    },
    'starred_event' => {
      icon: 'bi-star',
      sentence: -> { I18n.t('models.notification.starred_event', account_name: strong_text(circle.name), event_name: strong_text(notifiable.name)) },
      link: -> { [I18n.t('models.notification.link_view_event'), notifiable.url] }
    },
    'created_order' => {
      icon: 'bi-ticket-detailed-fill',
      sentence: -> { I18n.t('models.notification.created_order', account_name: strong_text(notifiable.account.name), event_name: strong_text(notifiable.event.name)) },
      link: -> { [I18n.t('models.notification.link_view_event'), notifiable.event.url] }
    },
    # Feedback can outlive its event
    'left_feedback' => {
      icon: 'bi-chat-left-quote',
      sentence: lambda {
        account_name = strong_text(notifiable.account.name)
        if (event = notifiable.event)
          I18n.t('models.notification.left_feedback', account_name: account_name, event_name: strong_text(event.name))
        else
          I18n.t('models.notification.left_feedback_no_event', account_name: account_name)
        end
      },
      link: lambda {
        if (event = notifiable.event)
          [I18n.t('models.notification.link_view_event'), event.url]
        else
          [I18n.t('models.notification.link_view_profile'), profile_url(notifiable.account)]
        end
      }
    }
  }.freeze

  class_methods do
    def types
      TYPES.keys
    end
  end

  def sentence
    instance_exec(&TYPES.fetch(type)[:sentence]).html_safe
  end

  def link
    instance_exec(&TYPES.fetch(type)[:link])
  end

  def icon
    TYPES.fetch(type)[:icon]
  end

  private

  def gathering_url(path = '')
    "#{ENV['BASE_URI']}/g/#{circle.slug}#{path}"
  end

  def profile_url(account)
    "#{ENV['BASE_URI']}/u/#{account.username}"
  end

  # An event's dates in its own zone, unless it's evergreen
  def event_dates
    notifiable.concise_when_details(nil) unless notifiable.evergreen?
  end

  def safe_text(text)
    ERB::Util.html_escape(text.to_s)
  end

  def strong_text(text)
    "<strong>#{ERB::Util.html_escape(text.to_s)}</strong>"
  end
end
