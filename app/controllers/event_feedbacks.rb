Dandelion::App.controller do
  get '/o/:slug/feedback' do
    @organisation = organisation_from_params
    organisation_admins_only!
    @event_feedbacks = @organisation.event_feedbacks.includes(:account, event: :organisation)
    erb :'organisations/event_feedbacks'
  end

  get '/o/:organisation_slug/a/:slug/feedback' do
    @activity = activity_from_params
    activity_admins_only!
    @event_feedbacks = @activity.event_feedbacks.includes(:account, event: :organisation)
    erb :'activities/event_feedbacks'
  end

  get '/o/:organisation_slug/lg/:slug/feedback' do
    @local_group = local_group_from_params
    local_group_admins_only!
    @event_feedbacks = @local_group.event_feedbacks.includes(:account, event: :organisation)
    erb :'local_groups/event_feedbacks'
  end

  get '/e/:slug/feedback_report' do
    @event = event_from_params
    event_admins_only!
    event_feedbacks_with_answers = @event.event_feedbacks.and(:answers.ne => nil)
    halt 404 unless event_feedbacks_with_answers.exists?
    halt 404 unless event_feedbacks_with_answers.count >= 5 || Padrino.env == :development
    stash_partial(:'event_feedbacks/report', locals: { feedback: event_feedbacks_with_answers.joined, subject: 'this event', intro: t('controllers.event_feedbacks.intro_event') }, key: "/e/#{@event.slug}/feedback_report")
  end

  get '/e/:slug/feedback', provides: %i[html csv] do
    @event = event_from_params
    event_admins_only!
    @event_feedbacks = @event.event_feedbacks.includes(:account, event: :organisation)
    case content_type
    when :html
      erb :'events/event_feedbacks'
    when :csv
      @event_feedbacks.generate_csv(account: current_account, event: @event)
    end
  end

  get '/event_feedbacks/report' do
    sign_in_required!
    if request.xhr?
      cp(:'event_feedbacks/report', locals: { feedback: current_account.event_feedbacks_as_facilitator.and(:created_at.gte => 1.year.ago).joined, subject: 'this facilitator', intro: t('controllers.event_feedbacks.intro_facilitator') }, key: "/event_feedbacks/#{current_account.id}/report", expires: 7.days.from_now)
    else
      erb :'event_feedbacks/report'
    end
  end

  get '/event_feedbacks/feedback', provides: :txt do
    sign_in_required!
    current_account.event_feedbacks_as_facilitator.joined
  end

  get '/event_feedbacks/:id' do
    @event_feedback = EventFeedback.find(params[:id]) || not_found
    @event = @event_feedback.event
    event_admins_only!
    erb :'event_feedbacks/event_feedback'
  end

  post '/event_feedbacks/:id/destroy' do
    @event_feedback = EventFeedback.find(params[:id]) || not_found
    @event = @event_feedback.event
    @organisation = @event.organisation
    organisation_admins_only!
    @event_feedback.send_destroy_notification(current_account)
    @event_feedback.destroy
    redirect back
  end

  post '/event_feedbacks/:id/hard_destroy' do
    @event_feedback = EventFeedback.unscoped.find(params[:id]) || not_found
    @event = @event_feedback.event
    admins_only!
    @event_feedback.destroy!
    redirect "/e/#{@event.slug}/feedback"
  end

  get '/e/:slug/give_feedback' do
    @event = event_from_params
    @preview = @event.valid_feedback_preview_token?(params[:token])
    resolve_feedback_account! unless @preview
    @title = params[:email] ? t('controllers.event_feedbacks.title_for_account', event: @event.name, account: @account.name) : t('controllers.event_feedbacks.title', event: @event.name)
    @event_feedback = @event.event_feedbacks.build(account: @account)
    erb :'event_feedbacks/build'
  end

  post '/e/:slug/give_feedback' do
    @event = event_from_params
    halt 403 if @event.valid_feedback_preview_token?(params[:token])
    resolve_feedback_account!
    @title = t('controllers.event_feedbacks.title', event: @event.name)
    @event_feedback = @event.event_feedbacks.new(mass_assigning(params[:event_feedback], EventFeedback))
    @event_feedback.account = @account
    @event_feedback.publicly_visible = params[:publicly_visible]
    @event_feedback.anonymous = params[:anonymous]
    @event_feedback.answers = question_answer_pairs(params)
    unless @event_feedback.save
      flash[:error] = @event_feedback.errors.full_messages.to_sentence
      redirect back
    end
    flash[:notice] = t('controllers.event_feedbacks.thanks')

    last_completed_contribution = @event_feedback.account.account_contributions.and(payment_completed: true).order('created_at desc').first
    if !last_completed_contribution || last_completed_contribution.created_at < 1.month.ago
      redirect "/donate?event_feedback_id=#{@event_feedback.id}"
    elsif @event.organisation.events_including_cohosted.hinted(Event::HOSTS_INDEX).live.publicly_visible.future_current_evergreen.exists?
      redirect "/o/#{@event.organisation.slug}/events?gave_feedback=1"
    else
      redirect '/events'
    end
  end

  get '/event_feedbacks/:id/response' do
    @event_feedback = EventFeedback.find(params[:id]) || not_found
    @event = @event_feedback.event
    event_admins_only!
    partial :'event_feedbacks/response', locals: { event_feedback: @event_feedback }
  end

  post '/event_feedbacks/:id/response' do
    @event_feedback = EventFeedback.find(params[:id]) || not_found
    @event = @event_feedback.event
    event_admins_only!
    @event_feedback.response = params[:response]
    halt 400 unless @event_feedback.save
    @event_feedback.send_response
    200
  end

  get '/event_feedbacks/:id/public_answers/:i' do
    @event_feedback = EventFeedback.find(params[:id]) || not_found
    @event = @event_feedback.event
    event_admins_only!
    halt 403 unless @event_feedback.publicly_visible?
    partial :'event_feedbacks/public', locals: { event_feedback: @event_feedback, i: params[:i].to_i }
  end

  post '/event_feedbacks/:id/public_answers/:i' do
    @event_feedback = EventFeedback.find(params[:id]) || not_found
    @event = @event_feedback.event
    event_admins_only!
    # Its author didn't allow their written answers to be quoted publicly
    halt 403 unless @event_feedback.publicly_visible?
    @event_feedback.public_answers ||= @event_feedback.answers.map { |q, _a| [q, ''] }
    @event_feedback.public_answers[params[:i].to_i][1] = params[:public_answer]
    halt 422, @event_feedback.errors.full_messages.to_sentence unless @event_feedback.save
    200
  end
end
