Dandelion::App.controller do
  get '/events', provides: %i[html ics json] do
    @events = Event.live.publicly_visible
    @from = params[:from] ? parse_date(params[:from]) : Time.zone.today
    @to = params[:to] ? parse_date(params[:to]) : nil

    content_type = (parts = URI(request.url).path.split('.')
                    parts.length == 2 ? parts.last.to_sym : :html)

    @events = apply_events_order(@events)
    @events = apply_geo_filter(@events)
    @events = @events.and(:id.in => EventTagship.and(event_tag_id: params[:event_tag_id]).pluck(:event_id)) if params[:event_tag_id]
    %i[organisation activity local_group].each do |r|
      @events = @events.and("#{r}_id": params[:"#{r}_id"]) if params[:"#{r}_id"]
    end
    @events = apply_online_in_person_filter(@events)
    @events = @events.and(hidden_from_homepage: false) if params[:home]
    @events = @events.and(has_image: true) if params[:images]
    case content_type
    when :html
      if request.xhr?
        @events = @events.without_heavy_fields
        @events = @events.future(@from)
        @events = @events.and(:start_time.lt => @to + 1) if @to
        @events = @events.and(:id.in => Event.search(params[:q], @events).pluck(:id)) if params[:q]
        @boosted_event = EventBoost.pick_event_for_scope(@events) unless (params[:page] && params[:page].to_i > 1) || params[:home]
        @events = @events.browsable.with_key_includes
        @events = apply_random_or_trending_order(@events, @from)
        partial :'events/events'
      else
        @title = t('common.events')
        erb :'events/events'
      end
    when :json
      @events = @events.browsable.future(@from)
      @events = @events.and(:start_time.lt => @to + 1) if @to
      @events = @events.and(locked: false)
      @events = @events.and(:id.in => Event.search(params[:q], @events).pluck(:id)) if params[:q]
      map_json(@events)
    when :ics
      @events = @events.browsable.without_heavy_fields
      @events = @events.future
      @events = @events.and(:id.in => Event.search(params[:q], @events).pluck(:id)) if params[:q]
      @events = @events.limit(500)
      # Every param the feed's events depend on, those of the filters above included: one left out would let a filtered
      # feed be served as the whole one
      filters = params_digest(:order, :near, :north, :south, :east, :west, :event_tag_id, :organisation_id, :activity_id, :local_group_id,
                              :online, :in_person, :home, :images, :q)
      cp(key: "/events.ics?filters=#{filters}") { build_events_ical(@events, 'Dandelion') }
    end
  end

  get '/events/my', provides: %i[html ics] do
    sign_in_via_ics_key if content_type == :ics
    sign_in_required!
    case content_type
    when :html
      erb :'events/my'
    when :ics
      events = current_account.upcoming_events.without_heavy_fields.limit(500)
      cp(key: "/events/my.ics?account=#{current_account.id}") { build_events_ical(events, t('controllers.events.my_calendar_name')) }
    end
  end

  get '/events/new' do
    sign_in_required!(redirect_url: '/accounts/new?list_an_event=1')
    @event = Event.new
    if params[:draft_id] && (@draft = current_account.drafts.find(params[:draft_id]))
      @event.organisation = JSON.parse(@draft.json)['organisation_id']
    elsif params[:organisation_id]
      @event.organisation = Organisation.find(params[:organisation_id]) || not_found
    elsif params[:activity_id]
      @event.activity = Activity.find(params[:activity_id]) || not_found
      @event.organisation = @event.activity.organisation
    elsif params[:local_group_id]
      @event.local_group = LocalGroup.find(params[:local_group_id]) || not_found
      @event.organisation = @event.local_group.organisation
    end
    unless @event.organisation
      if current_account.organisations_for_creating_events.empty?
        redirect '/o/new'
      else
        redirect '/events'
      end
    end

    unless can_create_events_for_organisation?(@event.organisation) || @event.organisation.allow_event_submissions?
      flash[:error] = t('controllers.events.no_permission_create')
      redirect '/events'
    end

    if @event.organisation.contribution_reminder && !params[:contribution_skipped]
      redirect "#{@event.organisation.path}/contribute?return_to=#{CGI.escape(request.fullpath)}"
    else
      @event.location = 'Online'
      @event.feedback_questions = 'Comments/suggestions'
      @event.currency = @event.organisation.currency
      @event.suggested_donation = 0
      @event.coordinator = current_account
      @event.opt_in_organisation = true
      @event.opt_in_facilitator = true unless @event.organisation.name == current_account.name
      @event.ask_hear_about = true
      @event.reminder_hours_before = 24
      erb :'events_build/build'
    end
  end

  post '/events/new' do
    sign_in_required!
    @event = Event.new(mass_assigning(params[:event], Event))
    @event.organisation_id = params.dig(:event, :organisation_id)
    unless @event.organisation
      flash[:error] = t('controllers.events.error_saving')
      if current_account.organisations_for_creating_events.empty?
        redirect '/o/new'
      else
        redirect '/events'
      end
    end
    unless can_create_events_for_organisation?(@event.organisation) || @event.organisation.allow_event_submissions?
      flash[:error] = t('controllers.events.no_permission_create')
      redirect '/events'
    end
    @event.account = current_account
    @event.last_saved_by = current_account
    public_submission = !event_lock_admin?
    @event.locked = true if public_submission || (!@event.organisation.payment_method? && @event.paid_tickets?)
    if @event.save
      @event.send_public_submission_notification if public_submission
      redirect "#{@event.path}?created=1"
    else
      flash.now[:error] = t('controllers.events.error_saving')
      erb :'events_build/build'
    end
  end

  post '/events/draft' do
    sign_in_required!
    halt 400 unless params[:event] && params[:event][:name]

    attrs = {
      model: 'Event',
      name: params[:event][:name],
      url: request.referer || "#{ENV['BASE_URI']}/events/new",
      json: params[:event].to_json
    }
    draft = current_account.drafts.find(params[:draft_id]) if params[:draft_id]
    if draft
      halt 400 unless draft.update_attributes(attrs)
    else
      draft = current_account.drafts.create(attrs)
      halt 400 unless draft.persisted?
    end

    content_type :json
    { draft_id: draft.id.to_s }.to_json
  end

  post '/drafts/:id/destroy' do
    sign_in_required!
    draft = current_account.drafts.find(params[:id]) || not_found
    draft.destroy
    200
  end

  # Event URLs named events by id before they used slugs: /events/:id/... is now /e/:slug/...
  get '/events/:id', provides: %i[html ics json] do
    redirect_to_slug_url(Event.without_heavy_fields, '/events') { |event| event.path }
  end

  %i[get post].each do |verb|
    send(verb, '/events/:id/*') do
      redirect_to_slug_url(Event.unscoped, '/events') { |event| event.path }
    end
  end

  get '/e/:slug', provides: %i[html ics json jpg], prerender: true do
    session[:via] = params[:via] if params[:via]
    events = Event.with_key_includes.without(:voyage_embedding)
    @event = events.find_by_slug_or_id(slug: params[:slug]) || events.find_by(slug: params[:slug].downcase)
    unless @event
      # A cancelled event keeps its page, saying so
      @event = Event.cancelled_by_slug(params[:slug]) || not_found
      not_found unless content_type == :html
      @title = @event.name
      @organisation = @event.organisation
      # As for a live event, below: a locked event is only for its admins, cancelled or not
      kick!(redirect_url: ("#{@organisation.path}/events" if @organisation)) if @event.locked? && !event_admin?
      halt 410, erb(:'events/cancelled')
    end
    redirect request.url.sub("/e/#{params[:slug]}", @event.path) unless @event.slug == params[:slug]

    redirect @event.purchase_url if @event.minimal_only? && @event.purchase_url

    kick! unless @event.organisation
    kick!(redirect_url: "#{@event.organisation.path}/events") if @event.locked? && !event_admin?
    session[:return_to] = @event.path unless current_account
    halt 200 if request.head?

    if params[:order_id]
      @order = @event.orders.find_by_id_or_token(params[:order_id]) || not_found
    end
    if (params[:payment_request_id] || params[:billing_request_id]) && !params[:cancelled]
      gocardless_order = if params[:payment_request_id]
                           @event.orders.find_by(gocardless_payment_request_id: params[:payment_request_id])
                         else
                           @event.orders.find_by(gocardless_billing_request_id: params[:billing_request_id])
                         end
      @order = gocardless_order if gocardless_order
    end
    if @order && params[:success] && !@order.payment_completed? && @event.oc_slug
      @event.check_oc_event
      @order.reload
    end
    if @order && params[:success] && !@order.payment_completed? && @order.paypal_order_id
      begin
        EventPaymentMethod::Paypal.complete_if_paid(@order)
        @order.reload
      rescue Paypal::RequestError => e
        ErrorReporting.capture_exception(e)
      end
    end
    headers['Referrer-Policy'] = 'no-referrer' if @order
    unless @order&.payment_completed?
      # Returned from a payment provider
      # before the payment has been confirmed: show the pending card, which polls
      # /payment_completed, rather than the success card or the ticket form.
      @pending_order = @order if @order && (params[:success] || params[:payment_request_id] || params[:billing_request_id])
      @order = nil
    end
    @og_desc = when_details(@event) || t('controllers.events.on_demand')
    @title = @event.name
    @organisation = @event.organisation
    cohost = params[:cohost] && Organisation.find_by_slug_or_id(slug: params[:cohost])
    image_source = @event.image_source(cohost)
    # The page itself can show an image of its own (Event#page_image), while link previews, calendars and search
    # engines get the image listings show
    @page_image = @event.page_image_for(cohost)
    if image_source
      @event_image = image_source.image
      @og_image = image_source.image.encode('jpg', '-quality 90').thumb('1200x630').url
      @ical_image = @og_image
    elsif @event.organisation&.image
      @og_image = @event.organisation.image.encode('jpg', '-quality 90').thumb('1200x630').url
    end
    case content_type
    when :html
      @event.count_page_view if !request.xhr? && !request.is_crawler?

      if params[:ticket_form_only]
        partial :'purchase/purchase', layout: :minimal
      else
        @body_class = 'canvas'
        # Other sites can frame the full event page as well as the ticket form: framed, it's signed out (the
        # session cookie is SameSite=Lax), so there's nothing signed in to clickjack
        @embeddable = true
        erb :'events/event'
      end
    when :json
      @event.to_public_json
    when :ics
      (cal = @event.ical) ? cal.to_ical : not_found
    when :jpg
      @ical_image ? redirect(@ical_image) : not_found
    end
  end

  get '/event_sessions/:id', provides: %i[ics] do
    @event_session = EventSession.find(params[:id]) || not_found
    @event = @event_session.event || not_found
    locked_event_admins_only!
    @event_session.ical.to_ical
  end

  post '/e/:slug/ticket_type_waitships', provides: :json do
    @event = event_from_params
    locked_event_admins_only!

    validate_recaptcha(json: true)

    ticket_type = @event.ticket_types.find(params[:ticket_type_id]) || not_found
    WaitlistJoiner.new(event: @event, ticket_type: ticket_type, name: params[:name], email: params[:email], signed_in_account: current_account).call
    { ok: true }.to_json
  rescue WaitlistJoiner::Error => e
    halt 400, { error: e.message }.to_json
  end

  post '/e/:slug/waitship/new' do
    @event = event_from_params
    locked_event_admins_only!

    validate_recaptcha

    WaitlistJoiner.new(event: @event, name: params[:waitship][:name], email: params[:waitship][:email], signed_in_account: current_account).call
    redirect "#{@event.path}?added_to_waitlist=true"
  rescue WaitlistJoiner::Error => e
    flash[:error] = e.message
    redirect @event.path
  end

  # Email notifications for the discussion, before anyone has written in it: makes its post to subscribe to
  post '/e/:slug/subscribe_discussion' do
    sign_in_required!
    @event = event_from_params
    @commentable = @event
    commentable_viewers_only!
    @event.discussion_post!(current_account).subscriptions.find_or_create_by(account: current_account)
    200
  end

  # Discussion emails sent before 2026-10-15 link here to unsubscribe
  # A locked event is only for its admins (GET /e/:slug), so anyone else unsubscribing isn't told about it: the page names
  # no event and sets no @event, which the layout would describe (layouts/_event)
  %w[get post].each do |verb|
    send(verb, '/e/:slug/unsubscribe_discussion') do
      sign_in_required!
      event = event_from_params
      @event = event unless event.locked? && !event_admin?(event)
      if @event
        confirm_by_post!(t('controllers.events.unsubscribe_discussion_question', name: @event.name), button: t('controllers.events.unsubscribe_button'), cancel_path: @event.path, nav: @event)
      else
        confirm_by_post!(t('controllers.events.unsubscribe_this_discussion_question'), button: t('controllers.events.unsubscribe_button'))
      end
      event.discussion_post&.subscriptions&.and(account: current_account)&.destroy_all
      flash[:notice] = @event ? t('controllers.events.unsubscribed_from_discussion_of', name: @event.name) : t('controllers.events.unsubscribed_from_discussion')
      redirect @event ? @event.path : '/'
    end
  end

  get '/e/:slug/star' do
    sign_in_required!
    @event = event_from_params
    @event_star = @event.event_stars.find_by(account: current_account)
    partial :'events/star', locals: { event: @event, event_star: @event_star, block_edit: params[:block_edit] }
  end

  get '/e/:slug/block_controls' do
    sign_in_required!
    @event = event_from_params
    partial :'events/block_controls', locals: { event: @event, event_star: @event.event_stars.find_by(account: current_account) }
  end

  post '/e/:slug/do_star' do
    sign_in_required!
    @event = event_from_params
    @event.event_stars.create(account: current_account) # rubocop:disable Dandelion/UncheckedSave -- fails only if they've already starred it
    200
  end

  post '/e/:slug/unstar' do
    sign_in_required!
    @event = event_from_params
    @event_star = @event.event_stars.find_by(account: current_account)
    @event_star&.destroy
    200
  end

  get '/e/:slug/questions' do
    partial :'questions/questions', locals: { questions: params[:questions], preview: true }
  end

  get '/e/:slug/feedback_questions' do
    partial :'events/feedback_questions', locals: { questions: params[:questions] }
  end
end
