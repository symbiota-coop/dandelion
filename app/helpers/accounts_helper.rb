Dandelion::App.helpers do
  def link_omniauth_provider(account, omniauth_data = request.env['omniauth.auth'] || session['omniauth.auth'])
    return unless omniauth_data

    provider = Provider.object(omniauth_data['provider'])
    # atproto uses info.did instead of uid
    provider_uid = omniauth_data['uid'] || omniauth_data.dig('info', 'did')
    raise "Missing provider UID for #{provider.display_name}" unless provider_uid

    account.provider_links.build(
      provider: provider.display_name,
      provider_uid: provider_uid,
      omniauth_hash: omniauth_data,
      before_email_confirmed: !account.email_confirmed? && !omniauth_email_verified?(omniauth_data, account.email)
    )
  end

  # Google gives an email only once it has verified it, but vouches for its current owner only for its own addresses:
  # another domain's address may have changed hands since (developers.google.com/identity/sign-in/web/backend-auth)
  def omniauth_email_verified?(omniauth_data, email)
    omniauth_email = omniauth_data.dig('info', 'email').to_s.downcase.strip
    omniauth_data['provider'] == 'google_oauth2' && email && omniauth_email == email.downcase.strip && omniauth_email.end_with?('@gmail.com', '@googlemail.com')
  end

  # Fails closed: an unset RECAPTCHA_SKIP_SECRET must not match a missing param (nil == nil)
  def recaptcha_skip_secret_valid?
    skip_secret = ENV['RECAPTCHA_SKIP_SECRET']
    skip_secret.present? && ActiveSupport::SecurityUtils.secure_compare(params[:recaptcha_skip_secret].to_s, skip_secret)
  end

  def validate_recaptcha(json: false)
    return unless ENV['RECAPTCHA_SECRET_KEY']

    verify_response = Faraday.new(request: { open_timeout: 5, timeout: 10 }) { |f| f.request :url_encoded }.post(
      ENV['RECAPTCHA_VERIFY_URL'],
      secret: ENV['RECAPTCHA_SECRET_KEY'],
      response: params['g-recaptcha-response']
    )
    captcha_response = JSON.parse(verify_response.body)
    return if captcha_response['success'] == true

    msg = t('helpers.accounts_helper.bot', email: ENV['CONTACT_EMAIL'])
    if json
      halt 400, { error: msg }.to_json
    else
      flash[:error] = msg
      redirect(back)
    end
  end

  # For adding someone by email (a follower, a gathering member): the account with params[:email], made if there's none.
  # Redirects back if there's no email or the account can't be made
  def account_from_email_param!
    unless params[:email]
      flash[:error] = t('helpers.accounts_helper.email_required')
      redirect back
    end

    account = Account.find_by(email: params[:email].downcase.strip)
    return account if account

    account = Account.new(name: params[:email].split('@').first, email: params[:email], password: Account.generate_password)
    return account if account.save

    flash[:error] = t('helpers.accounts_helper.not_saved_html')
    redirect back
  end

  # Someone's organisationship, activityship or local_groupship, to make them an admin. It's never created here: that
  # would make anyone on the site a follower without asking them, and an organisation's admins see its followers' emails.
  # Someone who doesn't follow yet is added by their email first, which the admin then already knows
  def followership_to_make_admin!(followerships, account_id)
    followerships.find_by(account_id: account_id) || halt(422, t('helpers.accounts_helper.only_followers_made_admins'))
  end

  def load_context
    if params[:organisation_id]
      @organisation = Organisation.find(params[:organisation_id])
    elsif params[:activity_id]
      @activity = Activity.find(params[:activity_id])
    elsif params[:local_group_id]
      @local_group = LocalGroup.find(params[:local_group_id])
    elsif params[:event_id]
      @event = Event.find(params[:event_id])
    end
  end

  def handle_successful_account_creation
    flash[:notice] = t('helpers.accounts_helper.created_html')
    unless params[:recaptcha_skip_secret]
      @account.sign_ins.create!(request: request)
      start_session!(@account)
    end

    if params[:list_an_event]
      redirect '/events/new'
    elsif params[:organisation_id]
      @organisation ||= Organisation.find(params[:organisation_id])
      @account.associate_with_organisation!(@organisation, skip_welcome: params[:skip_welcome])

      halt 200, erb(:'accounts/minimal_subscribe_success', layout: false) if params[:minimal_subscribe]

      redirect "/accounts/edit?organisation_id=#{@organisation.id}"
    elsif params[:activity_id] || params[:local_group_id] || params[:event_id]
      associate_account_with_context(@account)
      redirect_to_edit_with_context
    elsif (return_to = session.delete(:return_to))
      redirect return_to
    else
      redirect '/accounts/edit'
    end
  end

  def handle_existing_account(existing_account)
    if params[:organisation_id] || params[:activity_id] || params[:local_group_id] || params[:event_id]
      associate_account_with_context(existing_account)
      if params[:recaptcha_skip_secret]
        200
      else
        flash[:notice] = t('helpers.accounts_helper.on_the_list')
        redirect(back)
      end
    else
      flash[:error] = t('helpers.accounts_helper.already_registered')
      redirect '/accounts/sign_in'
    end
  end

  def associate_account_with_context(account)
    if params[:organisation_id]
      @organisation ||= Organisation.find(params[:organisation_id])
      account.associate_with_organisation!(@organisation, skip_welcome: params[:skip_welcome])
    elsif params[:activity_id]
      @activity ||= Activity.find(params[:activity_id])
      account.associate_with_activity!(@activity)
    elsif params[:local_group_id]
      @local_group ||= LocalGroup.find(params[:local_group_id])
      account.associate_with_local_group!(@local_group)
    elsif params[:event_id]
      @event ||= Event.find(params[:event_id])
      account.associate_with_event!(@event)
    end
  end

  def redirect_to_edit_with_context
    if params[:activity_id]
      redirect "/accounts/edit?activity_id=#{@activity.id}"
    elsif params[:local_group_id]
      redirect "/accounts/edit?local_group_id=#{@local_group.id}"
    elsif params[:event_id]
      redirect "/accounts/edit?event_id=#{@event.id}"
    end
  end
end
