Dandelion::App.controller do
  get '/o/:organisation_slug/a/:slug/apply' do
    @activity = activity_from_params
    locked_activity_admins_only!
    @activityship = @activity.activityships.find_by(account: current_account)
    #  redirect "#{@activity.path}/join" if @activity.privacy == 'open'
    @account = current_account || Account.new
    erb :'activity_applications/apply'
  end

  post '/o/:organisation_slug/a/:slug/apply' do
    @activity = activity_from_params
    locked_activity_admins_only!

    account_params = params[:account].is_a?(Hash) ? params[:account] : {}
    if current_account
      # Signed in, the application is their own, whatever email a forged form gives, and applying doesn't change theirs
      @account = current_account
      saved = save_or_update_account_from_email_form(@account, account_params.except('email'))
    else
      validate_recaptcha

      redirect back unless account_params[:email].is_a?(String)
      if (@account = Account.find_by(email: account_params[:email].downcase.strip))
        # Anyone can give someone else's email, so this may not be the account's own doing
        submitted_signed_out = true
        saved = true
      else
        @account = Account.new(mass_assigning(account_params, Account))
        saved = @account.save
      end
    end
    unless saved
      flash.now[:error] = t('controllers.activity_applications.problem_saving')
      halt 400, erb(:'activity_applications/apply')
    end

    if @activity.activityships.find_by(account: @account)
      flash[:notice] = t('controllers.activity_applications.already_part')
      redirect back
    end

    @activity_application = @activity.activity_applications.build(
      account: @account,
      via: params[:via],
      status: 'Pending',
      answers: question_answer_pairs(params),
      location: (account_params[:location] unless @activity.hide_location),
      gender: (account_params[:gender] unless @activity.hide_gender),
      submitted_signed_out: submitted_signed_out
    )
    # Each application emails the admins, so signed out, an address can have one waiting at a time
    RecordLock.hold(@account) do
      if submitted_signed_out && @activity.activity_applications.pending.find_by(account: @account)
        flash[:notice] = t('controllers.activity_applications.already_applied')
        redirect back
      end

      unless @activity_application.save
        flash.now[:error] = t('controllers.activity_applications.problem_saving')
        halt 400, erb(:'activity_applications/apply')
      end
    end
    redirect "#{@activity.path}/apply?applied=true"
  end

  get '/o/:organisation_slug/a/:slug/applications' do
    @activity = activity_from_params
    activity_admins_only!
    @from = parse_date(params[:from]) if params[:from]
    @to = parse_date(params[:to]) if params[:to]
    @activity_applications = @activity.activity_applications.includes(:account)
    @activity_applications = @activity_applications.and(:account_id.in => Account.search(params[:q], child_scope: @activity_applications, regex_search: true, emails: true).pluck(:id)) if params[:q]
    @activity_applications = @activity_applications.and(:word_count.gte => params[:min_word_count]) if params[:min_word_count]
    @activity_applications = @activity_applications.and(:word_count.lte => params[:max_word_count]) if params[:max_word_count]
    @activity_applications = @activity_applications.and(:account_id.in => @activity.applicants.and(has_image: true).pluck(:id)) if params[:photo]
    @activity_applications = @activity_applications.with_location_shown_to(current_account) if params[:location]
    @gender = params[:gender] || 'All'
    @activity_applications = case @gender
                             when 'All'
                               @activity_applications
                             when 'Man'
                               @activity_applications.with_gender_shown_to(current_account, ['Man', 'Cis Man'])
                             when 'Woman'
                               @activity_applications.with_gender_shown_to(current_account, ['Woman', 'Cis Woman'])
                             else
                               # Those with no gender the admin can see included, so a hidden one isn't given away by its absence
                               @activity_applications.without_gender_shown_to(current_account, ['Man', 'Woman', 'Cis Man', 'Cis Woman'])
                             end
    @status = params[:status] || 'Pending'
    @activity_applications = @activity_applications.and(status: @status) unless @status == 'All'
    @activity_applications = @activity_applications.and(statused_by: params[:statused_by]) if params[:statused_by]
    @activity_applications = @activity_applications.and(:created_at.gte => @from) if @from
    @activity_applications = @activity_applications.and(:created_at.lt => @to + 1) if @to
    @order = params[:order] || 'created_at'
    @activity_applications = @activity_applications.order("#{@order} desc")
    @points = @activity_applications.and(:account_id.in => @activity.applicants.and(:coordinates.ne => nil).location_shown_to(current_account).pluck(:id))
    erb :'activity_applications/activity_applications'
  end

  # A POST: it emails the CSV, so a GET could send it from an <img> on any page
  post '/o/:organisation_slug/a/:slug/applications/csv' do
    @activity = activity_from_params
    activity_admins_only!
    @activity.send_applications_csv(current_account)
    flash[:notice] = t('controllers.activity_applications.csv_emailed')
    redirect back
  end

  get '/o/:organisation_slug/a/:slug/activity_applications/latest' do
    sign_in_required!
    @activity = activity_from_params
    @activity_application = @activity.activity_applications.order('created_at desc').and(account_id: current_account.id).first || not_found
    @account = @activity_application.account
    erb :'activity_applications/view'
  end

  get '/o/:organisation_slug/a/:slug/activity_applications/:activity_application_id' do
    @activity = activity_from_params
    activity_admins_only!
    @activity_application = @activity.activity_applications.find(params[:activity_application_id]) || not_found
    @account = @activity_application.account
    erb :'activity_applications/activity_application'
  end

  get '/o/:organisation_slug/a/:slug/activity_applications/:activity_application_id/set_status' do
    @activity = activity_from_params
    activity_admins_only!
    @activity_application = @activity.activity_applications.find(params[:activity_application_id]) || not_found
    partial :'activity_applications/set_status'
  end

  post '/o/:organisation_slug/a/:slug/activity_applications/:activity_application_id/set_status' do
    @activity = activity_from_params
    activity_admins_only!
    @activity_application = @activity.activity_applications.find(params[:activity_application_id]) || not_found
    halt 400 unless ActivityApplication.statuses.include?(params[:status])
    newly_accepted = params[:status] == 'Accepted' && !@activity_application.accepted?
    @activity_application.status = params[:status]
    @activity_application.statused_by = current_account
    @activity_application.statused_at = Time.now
    halt 422, @activity_application.errors.full_messages.to_sentence unless @activity_application.save
    # Only once it's saved, as it emails the applicant
    @activity_application.accept if newly_accepted
    200
  end

  post '/o/:organisation_slug/a/:slug/activity_applications/:activity_application_id/destroy' do
    @activity = activity_from_params
    activity_admins_only!
    @activity_application = @activity.activity_applications.find(params[:activity_application_id]) || not_found
    @activity_application.destroy
    redirect back
  end
end
