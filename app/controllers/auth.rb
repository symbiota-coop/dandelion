Dandelion::App.controller do
  get '/atproto/oauth-client-metadata.json', provides: :json do
    content_type 'application/json'
    AtprotoKeyManager.client_metadata.to_json
  end

  get '/auth/failure' do
    @body_class = 'lavender-wash'
    paused_until = session.delete('sign_in_paused_until')
    flash.now[:error] = if params[:message] == 'sign_in_paused' && paused_until
                          wait = distance_of_time_in_words(Time.now, Time.at([paused_until.to_i, Time.now.to_i + 1].max))
                          "<strong>#{t('controllers.auth.too_many_wrong_passwords')}</strong> #{t('controllers.auth.try_again_in', wait: wait)}"
                        elsif params[:message] == 'bluesky_busy'
                          t('controllers.auth.bluesky_busy')
                        else
                          "<strong>#{t('controllers.auth.hmm')}</strong> #{t('controllers.auth.problem_signing_in')}"
                        end
    erb :'accounts/sign_in'
  end

  %w[get post].each do |method|
    send(method, '/auth/:provider/callback') do
      account = if env['omniauth.auth']['provider'] == 'account'
                  Account.find(env['omniauth.auth']['uid'])
                else
                  env['omniauth.auth'].delete('extra')
                  @provider = Provider.object(env['omniauth.auth']['provider'])
                  # atproto uses info.did instead of uid
                  provider_uid = env['omniauth.auth']['uid'] || env['omniauth.auth'].dig('info', 'did')
                  # Resolve handle, avatar, and display name for atproto
                  begin
                    if env['omniauth.auth']['provider'] == 'atproto' && provider_uid && (profile = AtprotoClient.new.get_profile(provider_uid))
                      env['omniauth.auth']['info']['handle'] = profile['handle']
                      env['omniauth.auth']['info']['avatar'] = profile['avatar']
                      env['omniauth.auth']['info']['name'] = profile['displayName']
                    end
                  rescue StandardError => e
                    # Signing in goes on without the profile
                    ErrorReporting.capture_exception(e)
                  end
                  ProviderLink.find_for(@provider.display_name, provider_uid)&.account
                end
      if current_account && env['omniauth.auth']['provider'] != 'account' # already signed in; ask before connecting
        if account # someone's already connected
          flash[:error] = t('controllers.auth.already_connected')
          redirect '/accounts/providers'
        end
        verification_required!(return_to: '/accounts/providers', notice: t('controllers.auth.connect_code', provider: @provider.display_name))
        # The OAuth flow can be started by a cross-site GET, so linking waits for a same-origin POST
        session['omniauth.connect'] = env['omniauth.auth']
        @account = current_account
        @nickname = @provider.nickname.call(env['omniauth.auth'])
        erb :'accounts/confirm_provider'
      elsif account # not signed in
        account.sign_ins.create!(request: request)
        start_session!(account)
        flash[:notice] = t('controllers.auth.signed_in')
        redirect session.delete(:return_to) || '/'
      else
        # Named, so someone sent here by another's sign-in sees whose account they'd be linking
        identity = @provider.nickname.call(env['omniauth.auth']) || provider_uid
        not_connected = if @provider.display_name == 'Ethereum'
                          t('controllers.auth.not_connected_address_html', provider: @provider.display_name, identity: identity)
                        else
                          t('controllers.auth.not_connected_account_html', provider: @provider.display_name, identity: identity)
                        end
        flash.now[:notice] = "<i class=\"#{@provider.icon}\"></i> #{not_connected}"
        session['omniauth.auth'] = env['omniauth.auth']
        @account = Account.new
        @account.name = env['omniauth.auth']['info']['name']
        @account.email = env['omniauth.auth']['info']['email']
        # @account.image_url = @provider.image.call(env['omniauth.auth'])
        link_omniauth_provider(@account)
        erb :'accounts/new'
      end
    end
  end

  post '/accounts/providers/confirm' do
    sign_in_required!
    verification_required!(return_to: '/accounts/providers', notice: t('controllers.auth.connect_account_code'))
    omniauth_data = session.delete('omniauth.connect') || redirect('/accounts/providers')
    @provider = Provider.object(omniauth_data['provider']) || redirect('/accounts/providers')
    provider_uid = omniauth_data['uid'] || omniauth_data.dig('info', 'did')
    if ProviderLink.find_for(@provider.display_name, provider_uid)
      flash[:error] = t('controllers.auth.already_connected')
    else
      link_omniauth_provider(current_account, omniauth_data)
      if current_account.save
        flash[:notice] = "<i class=\"#{@provider.icon}\"></i> #{t('controllers.auth.connected')}"
      else
        flash[:error] = t('controllers.auth.error_connecting')
      end
    end
    redirect '/accounts/providers'
  end

  post '/accounts/providers/cancel' do
    session.delete('omniauth.connect')
    redirect '/accounts/providers'
  end
end
