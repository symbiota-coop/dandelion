Dandelion::App.controller do
  get '/g/:slug/teams/new' do
    @gathering = gathering_from_params
    membership_required!
    @team = Team.new
    erb :'teams/build'
  end

  post '/g/:slug/teams/new' do
    @gathering = gathering_from_params
    membership_required!
    @team = @gathering.teams.build(mass_assigning(params[:team], Team))
    @team.account = current_account
    if @team.save
      @team.teamships.create!(account: current_account, gathering: @gathering)
      redirect "/g/#{@gathering.slug}/teams/#{@team.id}"
    else
      erb :'teams/build'
    end
  end

  get '/g/:slug/teams' do
    @gathering = gathering_from_params
    membership_required!
    if request.xhr?
      partial :'teams/teams'
    else
      erb :'teams/teams'
    end
  end

  get '/g/:slug/teams/:id' do
    @gathering = gathering_from_params
    membership_required!
    @team = @gathering.teams.find(params[:id]) || not_found
    if request.xhr?
      partial :'teams/team'
    else
      erb :'teams/team', layout: 'layouts/teams'
    end
  end

  get '/g/:slug/teams/:id/edit' do
    @gathering = gathering_from_params
    membership_required!
    @team = @gathering.teams.find(params[:id]) || not_found
    erb :'teams/build'
  end

  post '/g/:slug/teams/:id/edit' do
    @gathering = gathering_from_params
    membership_required!
    @team = @gathering.teams.find(params[:id]) || not_found
    if @team.update_attributes(mass_assigning(params[:team], Team))
      redirect "/g/#{@gathering.slug}/teams/#{@team.id}"
    else
      erb :'teams/build'
    end
  end

  post '/g/:slug/teams/:id/destroy' do
    @gathering = gathering_from_params
    membership_required!
    @team = @gathering.teams.find(params[:id]) || not_found
    @team.destroy
    redirect "/g/#{@gathering.slug}/teams"
  end

  post '/g/:slug/teamships/create' do
    @gathering = gathering_from_params
    @team = @gathering.teams.find(params[:team_id]) || not_found
    membership_required!
    Teamship.create(account: current_account, team: @team, gathering: @gathering) # rubocop:disable Dandelion/UncheckedSave -- fails only if they're already in it
    redirect back
  end

  post '/g/:slug/teamships/:id/destroy' do
    @gathering = gathering_from_params
    @teamship = @gathering.teamships.find(params[:id]) || not_found
    membership_required!
    own_or_gathering_admins_only!(@teamship)
    @teamship.destroy
    redirect back
  end

  post '/g/:slug/teamships/new' do
    @gathering = gathering_from_params
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    @teamship = @gathering.teamships.build(mass_assigning(params[:teamship], Teamship))
    if @teamship.save
      redirect "/g/#{@gathering.slug}/teams"
    else
      flash.now[:error] = t('controllers.teams.teamship_save_error_html')
      erb :'teams/teamship'
    end
  end

  # Team emails link here, with the recipient's unsubscribe token (Account#unsubscribe_token_for), which goes on to their teamship
  get '/g/:slug/teams/:id/unsubscribe' do
    @gathering = gathering_from_params
    @team = @gathering.teams.find(params[:id])
    account = Account.from_unsubscribe_token(@team, params[:token]) || current_account
    # Before not_found, so only members learn whether the team is the gathering's
    membership_required!(@gathering, account)
    not_found unless @team
    @teamship = @team.teamships.find_by(account: account)
    redirect "/g/#{@gathering.slug}/teams/#{@team.id}" unless @teamship

    redirect "/g/#{@gathering.slug}/teamships/#{@teamship.id}/unsubscribe#{"?token=#{CGI.escape(params[:token])}" if params[:token]}"
  end

  get '/g/:slug/teamships/:id/subscribe' do
    @gathering = gathering_from_params
    @teamship = @gathering.teamships.find(params[:id]) || not_found
    @team = @teamship.team
    membership_required!
    own_or_gathering_admins_only!(@teamship)
    partial :'teams/subscribe', locals: { teamship: @teamship }
  end

  post '/g/:slug/teamships/:id/set_subscribe' do
    @gathering = gathering_from_params
    @teamship = @gathering.teamships.find(params[:id]) || not_found
    @team = @teamship.team
    membership_required!
    own_or_gathering_admins_only!(@teamship)
    @teamship.set(unsubscribed: false)
    if request.xhr?
      200
    else
      (flash[:notice] = t('controllers.teams.subscribed', team: @team.name)
       redirect('/accounts/subscriptions'))
    end
  end

  # Where team emails' links end up (/g/:slug/teams/:id/unsubscribe)
  %w[get post].each do |verb|
    send(verb, '/g/:slug/teamships/:id/unsubscribe') do
      @gathering = gathering_from_params
      @teamship = @gathering.teamships.find(params[:id]) || not_found
      @team = @teamship.team
      # The link in the teamship's own account's email needs no one signed in
      unless (link_account = Account.from_unsubscribe_token(@team, params[:token])) && link_account.id == @teamship.account_id
        membership_required!
        own_or_gathering_admins_only!(@teamship)
      end
      confirm_by_post!(t('controllers.teams.unsubscribe_confirm', team: @team.name, email: @teamship.account.email), button: t('controllers.teams.unsubscribe_button'), cancel_path: "/g/#{@gathering.slug}/teams/#{@team.id}",
                                                                                         hidden: { token: params[:token] }.compact,
                                                                                         # The gathering's nav, only for a member signed in (see /g/:slug/unsubscribe)
                                                                                         nav: (@gathering if find_membership(@gathering, current_account)))
      @teamship.set(unsubscribed: true)
      @team.subscriptions.and(account: @teamship.account).destroy_all
      halt 200 if request.xhr?

      flash[:notice] = t('controllers.teams.unsubscribed', team: @team.name)
      # Someone here by the token alone isn't signed in, so has no subscriptions page
      redirect current_account ? '/accounts/subscriptions' : '/'
    end
  end
end
