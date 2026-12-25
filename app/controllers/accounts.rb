Dandelion::App.controller do
  get '/accounts', provides: :json do
    halt 400 unless params[:q] || params[:id]

    @accounts = Account.publicly_visible
    @accounts = @accounts.and(id: params[:id]) if params[:id]
    accounts = @accounts.only(:name, :username)
    if params[:q]
      # Best matches first, as the search ranks them: a query on the ids would return them in natural order
      # Whole-word matches before those on part of a name (Account.autocomplete_fields)
      ids = Account.search(params[:q], @accounts, limit: 20, phrase_boost: 2).pluck(:id)
      accounts_by_id = accounts.and(:id.in => ids).index_by(&:id)
      accounts = ids.filter_map { |id| accounts_by_id[id] }
    end
    case content_type
    when :json
      {
        results: accounts.map { |account| { id: account.id.to_s, text: "#{account.name} (#{account.username})" } }
      }.to_json
    end
  end

  post '/confirm_email' do
    sign_in_required!
    current_account.send_confirmation_email
    flash[:notice] = t('controllers.accounts.confirm_email_sent')
    redirect '/accounts/edit'
  end

  # The link signs in (sign_in_via_link_token) but confirms only with the button, which a mail scanner opening the link won't press.
  # A site admin's link doesn't sign them in (refuse_link_sign_in_for_site_admin), so a browser already signed in as the
  # link's account, as theirs is once they've signed in, uses it as it is
  get '/confirm_email/:link_token' do
    sign_in_required!
    link_token = params[:link_token].to_s
    link_for_current_account = Account.find_by(link_token: link_token) == current_account && !Account.link_token_expired?(link_token)
    if !@signed_in_via_email && !link_for_current_account
      flash[:error] = t('controllers.accounts.confirmation_link_invalid')
      redirect '/accounts/edit'
    elsif current_account.email_confirmed?
      flash[:notice] = t('controllers.accounts.already_confirmed')
      redirect '/accounts/edit'
    else
      # The session vouches for the link, so the button needn't carry the link token
      session[:confirming_email] = current_account.email
      erb :'accounts/confirm_email'
    end
  end

  # Where sign_in_from_email sends the first link sign in to an unconfirmed account in a browser that didn't set it up,
  # which signed out other browsers
  get '/accounts/confirm_email' do
    sign_in_required!
    redirect '/accounts/edit' unless session[:confirming_email] == current_account.email && !current_account.email_confirmed?
    @confirm_email_later = session[:confirm_email_later] || '/'
    erb :'accounts/confirm_email'
  end

  # Not now: stop asking at each link sign in (Account#end_sessions_for_first_email_sign_in!)
  post '/accounts/confirm_email/later' do
    sign_in_required!
    confirming_email = session.delete(:confirming_email)
    current_account.set(confirm_email_prompt_owed: false) if confirming_email && confirming_email == current_account.email
    redirect session.delete(:confirm_email_later) || '/'
  end

  post '/accounts/confirm_email' do
    sign_in_required!
    session.delete(:confirm_email_later)
    confirming_email = session.delete(:confirming_email)
    unless confirming_email && confirming_email == current_account.email
      flash[:error] = t('controllers.accounts.confirmation_link_invalid')
      redirect '/accounts/edit'
    end
    unless current_account.email_confirmed?
      undone = confirm_email_of(current_account, same_browser: account_set_up_in_this_session?(current_account))
      start_session!(current_account) # confirm_email_of may have revoked sessions
    end
    flash[:notice] = undone || t('controllers.accounts.email_confirmed')
    redirect '/accounts/edit'
  end

  get '/accounts/sign_in' do
    @body_class = 'lavender-wash'
    erb :'accounts/sign_in'
  end

  get '/accounts/ethereum' do
    # Taken, not read, so a reload or Back goes through /auth/ethereum for a fresh nonce rather than signing a spent or expired one
    @siwe_template = session.delete(OmniAuth::Strategies::Ethereum::TEMPLATE_SESSION_KEY)
    redirect '/auth/ethereum' unless @siwe_template
    @title = t('controllers.accounts.sign_in_with_ethereum')
    @body_class = 'lavender-wash'
    erb :'accounts/ethereum'
  end

  get '/accounts/sign_in_code' do
    @body_class = 'lavender-wash'
    not_found unless params[:account_id]
    @account = Account.find(params[:account_id]) || not_found
    erb :'accounts/requested_sign_in_code'
  end

  post '/accounts/sign_in_code' do
    @body_class = 'lavender-wash'
    if params[:email] && (@account = Account.find_by(email: params[:email].downcase.strip))
      flash.now[:notice] = RecipientLimit.sign_in_code_withheld_message unless @account.send_sign_in_code
      @show_email = true
      erb :'accounts/requested_sign_in_code'
    elsif params[:code]
      redirect "/?sign_in_code=#{CGI.escape(params[:code].strip)}"
    else
      flash[:error] = t('controllers.accounts.no_account_for_email')
      redirect '/accounts/sign_in'
    end
  end

  # A POST: an <img src="/accounts/sign_out"> in an event's description or a bio would sign out everyone who saw it.
  # Links people kept to the GET get a page with the button
  %w[get post].each do |verb|
    send(verb, '/accounts/sign_out') do
      redirect '/' unless current_account
      confirm_by_post!(t('controllers.accounts.sign_out_question'), button: t('controllers.accounts.sign_out_button'))
      session.clear
      redirect '/'
    end
  end

  get '/accounts/new' do
    session.delete('omniauth.auth')
    @body_class = 'lavender-wash'
    @account = Account.new
    @account.default_currency ||= visitor_currency
    owner_from_params
    erb :'accounts/new'
  end

  post '/accounts/new' do
    @account = Account.new(mass_assigning(params[:account], Account))
    @account.password = Account.generate_password # not used
    @account.default_currency ||= visitor_currency
    @account.locale = Account.visitor_locale if @account.locale.blank? # the language they were reading in
    owner_from_params

    validate_recaptcha unless recaptcha_skip_secret_valid?
    omniauth_data = session['omniauth.auth'] if params[:omniauth_signup]
    if omniauth_data
      link_omniauth_provider(@account, omniauth_data)
      # Google has shown this is their address (omniauth_email_verified?), so there's nothing to confirm
      @account.skip_confirmation_email = email_verified_by_omniauth = omniauth_email_verified?(omniauth_data, @account.email)
    end

    saved = begin
      @account.save
    rescue Mongo::Error::OperationFailure => e
      # A concurrent signup (e.g. a double tap) can insert the same email after our uniqueness check
      raise unless e.code == 11_000 && @account.email && Account.find_by(email: @account.email.downcase.strip)

      false
    end
    existing_account = !saved && @account.email && Account.find_by(email: @account.email.downcase.strip)
    session.delete('omniauth.auth') if saved || existing_account || !params[:omniauth_signup]

    if saved
      @account.set(email_confirmed: true) if email_verified_by_omniauth
      handle_successful_account_creation
    elsif existing_account
      handle_existing_account(existing_account)
    elsif params[:recaptcha_skip_secret]
      400
    else
      flash.now[:error] = "<strong>#{t('controllers.accounts.oops')}</strong> #{t('controllers.accounts.errors_prevented_save')}"
      erb :'accounts/new'
    end
  end

  get '/accounts/edit' do
    sign_in_code_required!
    @account = current_account
    @account.default_currency ||= visitor_currency
    owner_from_params
    erb :'accounts/edit'
  end

  get '/accounts/subscriptions' do
    sign_in_code_required!
    @account = current_account
    @organisationships = @account.organisationships.includes(:organisation).select(&:organisation).sort_by { |organisationship| organisationship.organisation.name.to_s.downcase }
    @activityships_by_organisation_id = @account.activityships.includes(activity: :organisation).select(&:activity).sort_by { |activityship| activityship.activity.name.downcase }.group_by { |activityship| activityship.activity.organisation_id }
    # Local groups loaded without their shapes (LocalGroup.without_heavy_fields), rather than through includes
    local_groupships = @account.local_groupships.to_a
    @local_groups_by_id = LocalGroup.without_heavy_fields.includes(:organisation).and(:id.in => local_groupships.map(&:local_group_id)).index_by(&:id)
    @local_groupships_by_organisation_id = local_groupships.select { |local_groupship| @local_groups_by_id[local_groupship.local_group_id] }.sort_by { |local_groupship| @local_groups_by_id[local_groupship.local_group_id].name.downcase }.group_by { |local_groupship| @local_groups_by_id[local_groupship.local_group_id].organisation_id }
    @memberships = @account.memberships.includes(:gathering).select(&:gathering).sort_by { |membership| membership.gathering.name.downcase }
    @teamships_by_gathering_id = @account.teamships.includes(:team).select(&:team).sort_by { |teamship| teamship.team.name.downcase }.group_by(&:gathering_id)
    erb :'accounts/subscriptions'
  end

  get '/accounts/providers' do
    sign_in_required!
    @account = current_account
    erb :'accounts/providers'
  end

  # Asks for a code before showing the form, so what's typed into it isn't lost
  get '/accounts/password' do
    sign_in_required!
    verification_required!(return_to: '/accounts/password', notice: t('controllers.accounts.change_password_code'))
    @account = current_account
    erb :'accounts/password'
  end

  post '/accounts/password' do
    sign_in_required!
    verification_required!(return_to: '/accounts/password', notice: t('controllers.accounts.password_not_changed_code'))
    @account = current_account
    error = if !params[:password]
              t('controllers.accounts.enter_new_password')
            elsif params[:password] != params[:password_confirmation]
              t('controllers.accounts.passwords_mismatch')
            else
              @account.password = params[:password]
              if @account.save
                @account.revoke_sessions!
                start_session!(@account)
                flash[:notice] = t('controllers.accounts.password_changed')
                redirect '/accounts/password'
              end
              t('controllers.accounts.password_not_changed', errors: @account.errors.full_messages.to_sentence.downcase)
            end
    flash.now[:error] = error
    erb :'accounts/password'
  end

  # Asks for a code, as the password tab it's on does, so a session from a forwarded link can't sign out the account's owner
  post '/accounts/sign_out_other_browsers' do
    sign_in_required!
    verification_required!(return_to: '/accounts/password', notice: t('controllers.accounts.other_browsers_not_signed_out_code'))
    current_account.revoke_sessions!
    start_session!(current_account)
    flash[:notice] = t('controllers.accounts.other_browsers_signed_out')
    redirect '/accounts/password'
  end

  # The API key signs in to the API and MCP (sign_in_via_api_key), and the calendar key to the account's calendar feeds
  # (sign_in_via_ics_key), until they're replaced, so they're shown only to a session that entered a sign in code, not one
  # from a link in a forwarded email
  get '/accounts/api_key' do
    sign_in_required!
    verification_required!(return_to: '/accounts/api_key', notice: t('controllers.accounts.see_keys_code'))
    @account = current_account
    erb :'accounts/api_key'
  end

  post '/accounts/api_key' do
    sign_in_required!
    verification_required!(return_to: '/accounts/api_key', notice: t('controllers.accounts.api_key_not_replaced_code'))
    current_account.replace_api_key!
    flash[:notice] = t('controllers.accounts.api_key_replaced')
    redirect '/accounts/api_key'
  end

  post '/accounts/ics_key' do
    sign_in_required!
    verification_required!(return_to: '/accounts/api_key', notice: t('controllers.accounts.calendar_key_not_replaced_code'))
    current_account.replace_ics_key!
    flash[:notice] = t('controllers.accounts.calendar_key_replaced')
    redirect '/accounts/api_key'
  end

  # Changing the email asks for a sign in code, sent to the current address, so a session from a link in a forwarded email
  # can't take the account over. It has its own tab, as the password does, so the code isn't asked for in the middle of
  # editing the rest of the profile
  get '/accounts/email' do
    sign_in_required!
    verification_required!(return_to: '/accounts/email', notice: t('controllers.accounts.change_email_code'))
    @account = current_account
    erb :'accounts/email'
  end

  post '/accounts/email' do
    sign_in_required!
    verification_required!(return_to: '/accounts/email', notice: t('controllers.accounts.email_not_changed_code'))
    @account = current_account
    email = params[:email].to_s.downcase.strip
    if email == @account.email
      flash[:notice] = t('controllers.accounts.already_your_email')
      redirect '/accounts/email'
    elsif @account.update_attributes(email: email)
      @account.revoke_sessions!
      start_session!(@account)
      @account.send_confirmation_email # after revoke_sessions!, which ends the link token the email carries
      flash[:notice] = t('controllers.accounts.email_changed')
      redirect '/accounts/email'
    else
      flash.now[:error] = t('controllers.accounts.email_not_changed', errors: @account.errors.full_messages.to_sentence.downcase)
      @new_email = email
      @account.reset_email!
      erb :'accounts/email'
    end
  end

  # Deleting the account can't be undone, so like changing its email or password it needs a sign in code: a session from a
  # link in a forwarded email mustn't be able to delete it (the page shows the email it asks for)
  get '/accounts/delete' do
    sign_in_required!
    verification_required!(return_to: '/accounts/delete', notice: t('controllers.accounts.delete_account_code'))
    @account = current_account
    @gatherings_as_only_admin = @account.gatherings_as_only_admin.order('name asc').to_a
    erb :'accounts/delete'
  end

  post '/accounts/subscriptions' do
    sign_in_required!
    @account = current_account
    # Only the notification settings: changing the email goes through /accounts/email, which checks it's you
    if @account.update_attributes(mass_assigning((params[:account] || {}).slice(*Account.subscription_attributes), Account))
      flash[:notice] = t('controllers.accounts.preferences_saved')
      redirect back
    else
      flash[:error] = "<strong>#{t('controllers.accounts.oops')}</strong> #{t('controllers.accounts.errors_prevented_save')}"
      redirect '/accounts/edit'
    end
  end

  post '/accounts/edit' do
    sign_in_required!
    @account = current_account
    owner_from_params

    account_params = params[:account]
    if account_params.is_a?(Hash)
      # Changed on their own tabs, which ask for a sign in code: /accounts/password and /accounts/email
      account_params.delete('password')
      account_params.delete('email')
    end
    if account_params.is_a?(Hash) && @account.update_attributes(mass_assigning(account_params, Account))
      flash[:notice] = "<strong>#{t('controllers.accounts.awesome')}</strong> #{t('controllers.accounts.account_updated')}"
      @account.notifications_as_notifiable.and(type: 'updated_profile').destroy_all
      @account.notifications_as_notifiable.create! circle: @account, type: 'updated_profile'
      redirect(if params[:slug]
                 "/g/#{params[:slug]}"
               elsif @organisation
                 "/o/#{@organisation.slug}"
               elsif @activity
                 @activity.path
               elsif @local_group
                 @local_group.path
               elsif @event
                 "/e/#{@event.slug}"
               elsif @account.sign_ins_count == 1
                 '/'
               else
                 '/accounts/edit'
               end)
    else
      flash.now[:error] = "<strong>#{t('controllers.accounts.oops')}</strong> #{t('controllers.accounts.errors_prevented_save')}"
      erb :'accounts/edit'
    end
  end

  get '/accounts/privacyable/:p' do
    sign_in_required!
    @account = current_account
    halt 403 unless Account.privacyables.include?(params[:p])
    partial :'accounts/privacyable', locals: { p: params[:p] }
  end

  post '/accounts/set_privacyable/:p' do
    sign_in_required!
    @account = current_account
    halt 403 unless Account.privacyables.include?(params[:p])
    halt 400 unless Account.privacy_levels.include?(params[:level]) # none would make the field public
    current_account.set("#{params[:p]}_privacy": params[:level])
    200
  end

  post '/accounts/unhide' do
    sign_in_required!
    current_account.set(hidden: false)
    unless current_account.has_signed_in?
      current_account.set(sign_ins_count: 1)
      current_account.set(has_signed_in: true)
    end
    redirect back
  end

  # Account URLs named accounts by id before they used usernames: /accounts/:id/... is now /u/:username/...
  get '/accounts/:id' do
    redirect_to_slug_url(Account, '/accounts') { |account| "/u/#{account.username}" }
  end

  %i[get post].each do |verb|
    send(verb, '/accounts/:id/*') do
      pass unless BSON::ObjectId.legal?(params[:id]) # /accounts/privacyable/:p and the like
      redirect_to_slug_url(Account, '/accounts') { |account| "/u/#{account.username}" }
    end
  end

  post '/u/:username/feedback_summary' do
    @account = account_from_params
    kick! unless admin? || (current_account && @account == current_account)
    if !admin? && @account.feedback_summary_last_refreshed_at && @account.feedback_summary_last_refreshed_at > 24.hours.ago
      flash[:error] = t('controllers.accounts.feedback_summary_once_per_day')
    else
      @account.request_feedback_summary!
    end
    request.xhr? ? 200 : redirect(back('#feedback'))
  end

  get '/u/:username/feedback_summary' do
    @account = account_from_params
    kick! unless profile_not_hidden?(@account)
    partial :'event_feedbacks/feedback_summary', locals: { contents_only: true }
  end

  post '/u/:username/feedback_summary/delete' do
    @account = account_from_params
    kick! unless admin? || (current_account && @account == current_account)
    @account.set(feedback_summary: nil)
    @account.set(feedback_summary_last_refreshed_at: Time.now)
    flash[:notice] = t('controllers.accounts.feedback_summary_removed')
    redirect back('#feedback')
  end

  get '/u/:username', prerender: true do
    @account = account_from_params
    if request.xhr?
      if @account.private?
        partial :'accounts/private'
      else
        partial :'accounts/modal'
      end
    elsif @account.private? && (!current_account || (current_account.id != @account.id))
      flash[:error] = t('controllers.accounts.profile_private')
      redirect back
    else
      erb :'accounts/account'
    end
  end

  get '/u/:username/feedback_summary_email_preview' do
    sign_in_required!
    account = account_from_params
    kick! unless admin? || account == current_account
    email_html_csp!
    EmailHelper.html(:feedback_summary, account: account)
  end

  get '/u/:username/following' do
    @account = account_from_params
    kick! unless profile_viewable?(@account) && viewable?(@account, :following)
    partial :'accounts/following', locals: { accounts: @account.following, starred: @account.following_starred }
  end

  get '/u/:username/organisations' do
    @account = account_from_params
    kick! unless profile_viewable?(@account) && viewable?(@account, :organisations)
    organisations = Organisation.and(:id.in => @account.organisationships.and(hide_membership: false).pluck(:organisation_id))
    partial :'organisations/blocks', locals: { organisations: organisations }
  end

  get '/u/:username/local_groups' do
    @account = account_from_params
    kick! unless profile_viewable?(@account) && viewable?(@account, :local_groups)
    local_groups = LocalGroup.without_heavy_fields.and(:id.in => @account.local_groupships.and(hide_membership: false).pluck(:local_group_id))
    partial :'local_groups/blocks', locals: { local_groups: local_groups }
  end

  get '/u/:username/activities' do
    @account = account_from_params
    kick! unless profile_viewable?(@account) && viewable?(@account, :activities)
    activities = Activity.and(:id.in => @account.activityships.and(hide_membership: false).pluck(:activity_id))
    partial :'activities/blocks', locals: { activities: activities }
  end

  get '/u/:username/gatherings' do
    @account = account_from_params
    kick! unless profile_viewable?(@account) && viewable?(@account, :gatherings)
    gatherings = Gathering.and(:id.in => @account.memberships.pluck(:gathering_id)).and(listed: true).and(:privacy.ne => 'secret')
    partial :'gatherings/blocks', locals: { gatherings: gatherings }
  end

  get '/u/:username/followers' do
    @account = account_from_params
    kick! unless profile_viewable?(@account) && viewable?(@account, :followers)
    partial :'accounts/following', locals: { accounts: @account.followers }
  end

  post '/accounts/disconnect/:provider' do
    sign_in_required!
    verification_required!(return_to: '/accounts/providers', notice: t('controllers.accounts.disconnect_code'))
    @provider = Provider.object(params[:provider]) || not_found
    @account = current_account
    if @account.provider_links.find_by(provider: @provider.display_name)&.destroy
      flash[:notice] = "<i class=\"#{@provider.icon}\"></i> #{t('controllers.accounts.disconnected')}"
      redirect '/accounts/providers'
    else
      flash.now[:error] = "<strong>#{t('controllers.accounts.oops')}</strong> #{t('controllers.accounts.disconnect_failed')}"
      erb :'accounts/edit'
    end
  end

  post '/accounts/destroy' do
    sign_in_required!
    verification_required!(return_to: '/accounts/delete', notice: t('controllers.accounts.account_not_deleted_code'))
    if params[:email] && (params[:email] == current_account.email)
      # Refused while it's the only admin of a gathering (which the page lists) or a site admin
      unless current_account.destroy
        flash[:error] = t('controllers.accounts.account_not_deleted')
        redirect '/accounts/delete'
      end
      flash[:notice] = t('controllers.accounts.account_deleted')
      session.clear
      redirect '/'
    else
      flash[:error] = t('controllers.accounts.email_mismatch')
      redirect back
    end
  end

  get '/u/:username/show_feedback' do
    @account = account_from_params
    kick! unless profile_not_hidden?(@account)
    partial :'event_feedbacks/event_feedbacks', locals: { event_feedbacks: @account.public_event_feedbacks_as_facilitator }
  end

  # minimal

  get '/u/:username/feedback' do
    @account = account_from_params
    kick! unless profile_not_hidden?(@account)
    erb :'accounts/feedback', layout: (params[:minimal] ? 'minimal' : nil)
  end

  get '/u/:username/events' do
    @account = account_from_params
    kick! unless profile_not_hidden?(@account)
    events = Event.and(:id.in => EventFacilitation.and(:account_id.in => [@account.id] + @account.following_starred.pluck(:id)).pluck(:event_id)).live.publicly_visible.future.and(hidden_from_homepage: false).with_key_includes
    partial :'events/blocks', locals: { events: events }, layout: 'minimal'
  end
end
