Dandelion::App.helpers do
  def viewable?(account, privacyable, viewer: current_account, viewer_in_network: nil)
    viewer = permissions_account(viewer)
    return false unless account.respond_to?(privacyable) && account.send(privacyable) && (viewer || !Account.sensitive?(privacyable))
    return true if viewer && viewer.admin?

    case account.privacy_level(privacyable)
    when 'Public' then true
    when 'People I follow' then viewer_in_network || (viewer && (viewer.id == account.id || account.network.find(viewer.id)))
    when 'Only me' then viewer && viewer.id == account.id
    end
  end

  # A private profile (Account#private?) is visible only to its own account, and so are the lists on it
  def profile_viewable?(account)
    !account.private? || own_account?(account)
  end

  # What an account shows even before it signs in, like its feedback as a facilitator and the embeds of it, is refused
  # only when the account chose to hide its profile (hidden), not when it counts as private for never having signed in
  def profile_not_hidden?(account)
    !account.hidden? || own_account?(account)
  end

  def own_account?(account)
    current_account && current_account.id == account.id
  end

  def kick!(notice: "You don't have access to that page", redirect_url: nil, notice_type: :error)
    if request.xhr?
      halt 403
    else
      flash[notice_type] = notice
      session[:return_to] = request.url
      redirect(redirect_url || (current_account ? '/' : '/accounts/sign_in'))
    end
  end

  # A site admin, whether or not their powers are withheld in this session (site_admin_powers_withheld?)
  def admin?(account = current_account)
    account && account.admin?
  end

  # Site admins, in a session that was started by signing up, a password, a provider or a sign in code, not only by an
  # emailed link, which anyone the email is forwarded to can open (site_admin_powers_withheld?). An admin whose session
  # came from a link is emailed a sign in code, as verification_required! does, and comes back once they enter it
  def admins_only!
    kick! unless admin?
    site_admin_session_required! if site_admin_powers_withheld?
  end

  # The signed in site admin's session came only from an emailed link (account_set_up_in_this_session?), so their site
  # admin powers wait until they enter a sign in code: admins_only! asks for one, and every other permission here treats
  # them as if they weren't a site admin (permissions_account), while what their own roles give them still holds. Not
  # signing in with an API or calendar key, which are shown only to a session that entered a code
  def site_admin_powers_withheld?
    return false unless admin? && !@current_account_via_api_key && !@current_account_via_ics_key

    key = [current_account.id.to_s, session[:account_id], session[:session_token], session[:set_up_account]]
    @site_admin_powers_withheld = [key, !account_set_up_in_this_session?(current_account)] unless @site_admin_powers_withheld&.first == key
    @site_admin_powers_withheld.last
  end

  # The account to check a permission for: the account itself, except the signed in site admin while their powers are
  # withheld (site_admin_powers_withheld?), who's checked as a copy of their account that isn't a site admin
  def permissions_account(account)
    return account unless account&.admin? && account == current_account && site_admin_powers_withheld?

    @account_without_site_admin = nil unless @account_without_site_admin&.id == account.id
    @account_without_site_admin ||= Account.instantiate(account.attributes.merge('admin' => false))
  end

  # Emails the signed in site admin a sign in code, and comes back once they enter it (admins_only!)
  def site_admin_session_required!
    halt 403 if request.xhr?
    verification_required!(return_to: (request.get? ? request.url : (request.referer || '/')), notice: 'Enter it to use the admin pages.')
  end

  # Refuses access, as kick! does. A site admin whose powers are withheld (site_admin_powers_withheld?) may be refused
  # only for that, so they're asked for a sign in code first, and come back to be let in or refused once they enter it
  def refuse_access!(**options)
    site_admin_session_required! if site_admin_powers_withheld?
    kick!(**options)
  end

  def cached_permission(cache_name, record, account)
    cache = instance_variable_get(cache_name) || instance_variable_set(cache_name, {})
    key = [record&.class&.name, record&.id&.to_s, account&.id&.to_s, account&.admin?]
    cache.fetch(key) do
      cache[key] = yield
    end
  end

  def organisation_admin?(organisation = nil, account = current_account)
    account = permissions_account(account)
    organisation ||= @organisation
    cached_permission(:@organisation_admin_cache, organisation, account) do
      Organisation.admin?(organisation, account)
    end
  end

  def organisation_admins_only!
    refuse_access!(redirect_url: "/o/#{@organisation.slug}") unless organisation_admin?
  end

  def organisation_admins_or_event_managers?(organisation = nil, account = current_account)
    account = permissions_account(account)
    organisation ||= @organisation
    cached_permission(:@organisation_admins_or_event_managers_cache, organisation, account) do
      Organisation.admin_or_event_manager?(organisation, account)
    end
  end

  def organisation_admins_or_event_managers_only!
    refuse_access!(redirect_url: "/o/#{@organisation.slug}") unless organisation_admins_or_event_managers?
  end

  def can_create_events_for_organisation?(organisation = nil, account = current_account)
    account = permissions_account(account)
    organisation ||= @organisation
    cached_permission(:@can_create_events_for_organisation_cache, organisation, account) do
      Organisation.can_create_events_for_organisation?(organisation, account)
    end
  end

  def activity_admin?(activity = nil, account = current_account)
    account = permissions_account(account)
    activity ||= @activity
    cached_permission(:@activity_admin_cache, activity, account) do
      Activity.admin?(activity, account, organisation_admin: (organisation_admin?(activity.organisation, account) if activity))
    end
  end

  def activity_admins_only!
    refuse_access!(redirect_url: @activity.path) unless activity_admin?
  end

  # A locked activity is visible to its admins only: its page, and the feedback on its events
  def locked_activity_admins_only!
    refuse_access!(redirect_url: "/o/#{@activity.organisation.slug}") if @activity.locked? && !activity_admin?
  end

  def local_group_admin?(local_group = nil, account = current_account)
    account = permissions_account(account)
    local_group ||= @local_group
    cached_permission(:@local_group_admin_cache, local_group, account) do
      LocalGroup.admin?(local_group, account, organisation_admin: (organisation_admin?(local_group.organisation, account) if local_group))
    end
  end

  def local_group_admins_only!
    refuse_access!(redirect_url: @local_group.path) unless local_group_admin?
  end

  def event_admin?(event = nil, account = current_account)
    account = permissions_account(account)
    event ||= @event
    cached_permission(:@event_admin_cache, event, account) do
      Event.admin?(
        event,
        account,
        activity_admin: (activity_admin?(event.activity, account) if event&.activity),
        local_group_admin: (local_group_admin?(event.local_group, account) if event&.local_group),
        organisation_admin: (organisation_admin?(event.organisation, account) if event&.organisation)
      )
    end
  end

  def event_admins_only!
    refuse_access!(redirect_url: "/e/#{@event.slug}") unless event_admin?
  end

  # A locked event is visible to its admins only: its page (which checks this itself), its sessions' calendar files and
  # its waitlists
  def locked_event_admins_only!
    refuse_access!(redirect_url: ("/o/#{@event.organisation.slug}/events" if @event.organisation)) if @event.locked? && !event_admin?
  end

  def can_delete_event?(event = nil, account = current_account)
    account = permissions_account(account)
    event ||= @event
    return false unless event && account

    cached_permission(:@can_delete_event_cache, event, account) do
      if organisation_admin?(event.organisation, account)
        true
      else
        event.account_id == account.id && (
          organisation_admins_or_event_managers?(event.organisation, account) ||
          event.cohosts.any? { |cohost| organisation_admins_or_event_managers?(cohost, account) }
        )
      end
    end
  end

  def can_delete_event_only!
    refuse_access!(redirect_url: "/e/#{@event.slug}") unless can_delete_event?
  end

  # Admins and event managers of an event's organisation are revenue admins of it, so that's checked first, once per
  # organisation: otherwise each of an organisation's events costs several queries (its activity, local group and
  # organisation, and the event manager check), which made /o/:slug/events/stats take seconds for event managers
  def event_organisation_admin_or_event_manager?(event, account = current_account)
    account = permissions_account(account)
    return false unless event&.organisation_id && account

    cache = @event_organisation_admin_or_event_manager_cache ||= {}
    key = [event.organisation_id.to_s, account.id.to_s, account.admin?]
    cache.fetch(key) do
      # organisation_admins_or_event_managers? falls back to @organisation when given nil
      cache[key] = (organisation = event.organisation) && organisation_admins_or_event_managers?(organisation, account) ? true : false
    end
  end

  def event_revenue_admin?(event = nil, account = current_account)
    account = permissions_account(account)
    event ||= @event
    cached_permission(:@event_revenue_admin_cache, event, account) do
      next true if event_organisation_admin_or_event_manager?(event, account)

      Event.revenue_admin?(
        event,
        account,
        activity_admin: (activity_admin?(event.activity, account) if event&.activity),
        local_group_admin: (local_group_admin?(event.local_group, account) if event&.local_group),
        organisation_admin: (organisation_admin?(event.organisation, account) if event&.organisation)
      )
    end
  end

  def event_revenue_settings_admin?(event = nil, account = current_account)
    account = permissions_account(account)
    event ||= @event
    cached_permission(:@event_revenue_settings_admin_cache, event, account) do
      Event.revenue_settings_admin?(
        event,
        account,
        activity_admin: (activity_admin?(event.activity, account) if event&.activity),
        local_group_admin: (local_group_admin?(event.local_group, account) if event&.local_group),
        organisation_admin: (organisation_admin?(event.organisation, account) if event&.organisation)
      )
    end
  end

  def event_cohost_adder?(event = nil, account = current_account)
    account = permissions_account(account)
    event ||= @event
    cached_permission(:@event_cohost_adder_cache, event, account) do
      Event.cohost_adder?(
        event,
        account,
        organisation_admin: (organisation_admin?(event.organisation, account) if event&.organisation)
      )
    end
  end

  def event_cohost_remover?(event = nil, account = current_account)
    account = permissions_account(account)
    event ||= @event
    cached_permission(:@event_cohost_remover_cache, event, account) do
      Event.cohost_remover?(
        event,
        account,
        activity_admin: (activity_admin?(event.activity, account) if event&.activity),
        local_group_admin: (local_group_admin?(event.local_group, account) if event&.local_group),
        organisation_admin: (organisation_admin?(event.organisation, account) if event&.organisation)
      )
    end
  end

  def event_revenue_admins_only!
    refuse_access!(redirect_url: "/e/#{@event.slug}") unless event_revenue_admin?
  end

  def event_admins_or_revenue_admins_only!
    refuse_access!(redirect_url: "/e/#{@event.slug}") unless event_admin? || event_revenue_admin?
  end

  def event_email_viewer?(event = nil, account = current_account)
    account = permissions_account(account)
    event ||= @event
    cached_permission(:@event_email_viewer_cache, event, account) do
      Event.email_viewer?(
        event,
        account,
        event_admin: (event_admin?(event, account) if event&.show_emails),
        organisation_admin: (organisation_admin?(event.organisation, account) if event&.organisation)
      )
    end
  end

  def event_lock_admin?(event = nil, account = current_account)
    account = permissions_account(account)
    event ||= @event
    cached_permission(:@event_lock_admin_cache, event, account) do
      Event.lock_admin?(
        event,
        account,
        event_admin: (event_admin?(event, account) if event && !event.organisation.allow_event_submissions?),
        event_revenue_admin: (event_revenue_admin?(event, account) if event&.organisation&.allow_event_submissions?)
      )
    end
  end

  def event_participant?(event = nil, account = current_account)
    account = permissions_account(account)
    event ||= @event
    cached_permission(:@event_participant_cache, event, account) do
      Event.participant?(event, account, event_admin: event_admin?(event, account))
    end
  end

  def order_email_viewer?(order = nil, account = current_account)
    account = permissions_account(account)
    order ||= @order
    cached_permission(:@order_email_viewer_cache, order, account) do
      # Use @event when it's the order's event: an order loaded through a ticket (as on /e/:slug/tickets) would otherwise load it again
      event = order && (@event && order.event_id == @event.id ? @event : order.event)
      Order.email_viewer?(
        order,
        account,
        event_email_viewer: (event_email_viewer?(event, account) if event),
        event_admin: (event_admin?(event, account) if order&.opt_in_facilitator && event)
      )
    end
  end

  def ticket_email_viewer?(ticket = nil, account = current_account)
    account = permissions_account(account)
    ticket ||= @ticket
    cached_permission(:@ticket_email_viewer_cache, ticket, account) do
      # Use @event when it's the ticket's event, as order_email_viewer? does
      event = ticket && !ticket.order && (@event && ticket.event_id == @event.id ? @event : ticket.event)
      Ticket.email_viewer?(
        ticket,
        account,
        order_email_viewer: (order_email_viewer?(ticket.order, account) if ticket&.order),
        event_email_viewer: (event_email_viewer?(event, account) if event)
      )
    end
  end

  def donation_email_viewer?(donation = nil, account = current_account)
    account = permissions_account(account)
    donation ||= @donation
    cached_permission(:@donation_email_viewer_cache, donation, account) do
      Donation.email_viewer?(donation, account, order_email_viewer: (order_email_viewer?(donation.order, account) if donation&.order))
    end
  end

  def gathering_admin?(gathering = nil, account = current_account)
    account = permissions_account(account)
    gathering ||= @gathering
    cached_permission(:@gathering_admin_cache, gathering, account) do
      Gathering.admin?(gathering, account)
    end
  end

  def gathering_admins_only!
    refuse_access!(redirect_url: "/g/#{@gathering.slug}") unless gathering_admin?
  end

  # For a gathering record that's someone's own (a shift, teamship or optionship): refuses anyone but them and the
  # gathering's admins
  def own_or_gathering_admins_only!(record)
    return if (current_account && record.account_id == current_account.id) || gathering_admin?

    site_admin_session_required! if site_admin_powers_withheld?
    halt 403
  end

  # A private session can be changed by the account offering it, and by site admins
  def private_session_admin?(private_session = @private_session)
    current_account && (private_session.account_id == current_account.id || admin?(permissions_account(current_account)))
  end

  def own_private_session_only!(private_session = @private_session)
    refuse_access!(redirect_url: private_session.path) unless private_session_admin?(private_session)
  end

  def comment_admin?(comment = nil, account = current_account)
    account = permissions_account(account)
    comment ||= @comment
    cached_permission(:@comment_admin_cache, comment, account) do
      gathering = comment.commentable.gathering if comment && %w[Team Tactivity Mapplication].include?(comment.commentable_type)
      Comment.admin?(comment, account, gathering_admin: (gathering_admin?(gathering, account) if gathering))
    end
  end

  def commentable_viewer?(commentable = nil, account = current_account)
    account = permissions_account(account)
    commentable ||= @commentable
    cached_permission(:@commentable_viewer_cache, commentable, account) do
      Post.viewer?(
        commentable,
        account,
        event_participant: (event_participant?(commentable, account) if commentable.is_a?(Event)),
        activity_admin: (activity_admin?(commentable.activity, account) if commentable.is_a?(ActivityApplication))
      )
    end
  end

  def commentable_viewers_only!
    refuse_access! unless commentable_viewer?
  end

  def can_add_photo_to?(photoable, account = current_account)
    account = permissions_account(account)
    return false unless account && photoable

    case photoable
    when Gathering
      gathering_admin?(photoable, account)
    when Comment
      # As for the comment's file: only while its author can still see the discussion
      photoable.account_id == account.id && commentable_viewer?(photoable.commentable, account)
    when TicketType
      event_admin?(photoable.event, account)
    else
      false
    end
  end

  def sign_in_required!(notice: 'Please sign up or sign in to continue', redirect_url: '/accounts/new', notice_type: :notice)
    kick!(notice: notice, redirect_url: redirect_url, notice_type: notice_type) unless current_account
  end

  def sign_in_code_required!
    return if current_account

    if params[:account_id] && (@account = Account.find(params[:account_id]))
      sent = @account.send_sign_in_code
      kick!(notice: (RecipientLimit::SIGN_IN_CODE_WITHHELD unless sent), notice_type: :notice, redirect_url: "/accounts/sign_in_code?account_id=#{params[:account_id]}")
    else
      sign_in_required!
    end
  end

  # Site admins can browse (GET) a gathering's pages without being a member, but not act in it. Pass
  # site_admins: false for a GET that acts on the viewer's own membership
  def site_admin_browsing_gathering?(gathering, account, site_admins: true)
    site_admins && gathering && request.get? && admin?(permissions_account(account))
  end

  # The account's membership of the gathering, kept in @membership when it's the viewer's of @gathering, so a route that
  # checks membership needn't look it up again
  def find_membership(gathering, account)
    membership = gathering.memberships.find_by(account: account) if account && gathering
    @membership = membership if gathering && gathering == @gathering && account == current_account
    membership
  end

  def membership_required!(gathering = nil, account = current_account, site_admins: true)
    gathering ||= @gathering
    return if find_membership(gathering, account)
    return if site_admin_browsing_gathering?(gathering, account, site_admins: site_admins)

    site_admin_session_required! if site_admins && account == current_account && site_admin_powers_withheld?
    kick!(
      notice: 'You must be a member of that gathering to access that page',
      redirect_url: ("/g/#{gathering.slug}" if %w[open closed].include?(gathering.privacy))
    )
  end
end
