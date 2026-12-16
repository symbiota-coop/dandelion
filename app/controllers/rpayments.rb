Dandelion::App.controller do
  before do
    @event = event_from_params
    @organisation = @event.organisation
    organisation_admins_only!
  end

  get '/e/:event_slug/rpayments' do
    @rpayments = @event.rpayments.order('created_at desc')
    @rpayment = @event.rpayments.build(role: params[:role], amount: params[:amount], currency: params[:currency])
    erb :'rpayments/rpayments'
  end

  post '/e/:event_slug/rpayments/new' do
    @rpayment = @event.rpayments.new(mass_assigning(params[:rpayment], Rpayment))
    @rpayment.account = current_account
    if @rpayment.save
      redirect "/e/#{@event.slug}/rpayments"
    else
      flash.now[:error] = t('controllers.rpayments.save_error')
      erb :'rpayments/build'
    end
  end

  get '/e/:event_slug/rpayments/:id/edit' do
    @rpayment = @event.rpayments.find(params[:id]) || not_found
    request.xhr? ? partial(:modal_content, locals: { title: t('controllers.rpayments.edit_title'), form: :'rpayments/build' }) : erb(:'rpayments/build')
  end

  post '/e/:event_slug/rpayments/:id/edit' do
    @rpayment = @event.rpayments.find(params[:id]) || not_found
    if @rpayment.update_attributes(mass_assigning(params[:rpayment], Rpayment))
      redirect "/e/#{@event.slug}/rpayments"
    else
      flash.now[:error] = t('controllers.rpayments.save_error')
      erb :'rpayments/build'
    end
  end

  post '/e/:event_slug/rpayments/:id/destroy' do
    @rpayment = @event.rpayments.find(params[:id]) || not_found
    @rpayment.destroy
    redirect back
  end
end
