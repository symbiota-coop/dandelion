Dandelion::App.controller do
  get '/o/:slug/atproto/connect' do
    @organisation = organisation_from_params
    organisation_admins_only!
    erb :'organisations/atproto_connect'
  end

  post '/o/:slug/atproto/connect' do
    @organisation = organisation_from_params
    organisation_admins_only!

    @organisation.atproto_handle = params[:atproto_handle]&.strip&.delete_prefix('@')
    @organisation.atproto_app_password = params[:atproto_app_password]&.strip

    if @organisation.verify_and_set_atproto_credentials!
      flash[:notice] = t('controllers.organisations_atproto.connected')
      redirect "/o/#{@organisation.slug}/atproto/connect"
    else
      @organisation.atproto_handle = nil
      @organisation.atproto_app_password = nil
      flash.now[:error] = t('controllers.organisations_atproto.invalid_credentials')
      erb :'organisations/atproto_connect'
    end
  end

  post '/o/:slug/atproto/disconnect' do
    @organisation = organisation_from_params
    organisation_admins_only!
    @organisation.disconnect_atproto!
    flash[:notice] = t('controllers.organisations_atproto.disconnected')
    redirect "/o/#{@organisation.slug}/atproto/connect"
  end
end
