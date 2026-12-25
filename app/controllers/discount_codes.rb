Dandelion::App.controller do
  before do
    @discount_codes = owner_admins_only!.discount_codes
  end

  get '/discount_codes/new' do
    @discount_code = DiscountCode.new
    if @organisation
      @discount_code.fixed_discount_currency = @organisation.currency
    elsif @activity
      @discount_code.fixed_discount_currency = @activity.organisation.currency
    elsif @local_group
      @discount_code.fixed_discount_currency = @local_group.organisation.currency
    elsif @event
      @discount_code.fixed_discount_currency = @event.currency
    end
    erb :'discount_codes/build'
  end

  post '/discount_codes/new' do
    @discount_code = DiscountCode.new(mass_assigning(params[:discount_code], DiscountCode))
    @discount_code.account = current_account
    if @organisation
      @discount_code.codeable = @organisation
    elsif @activity
      @discount_code.codeable = @activity
    elsif @local_group
      @discount_code.codeable = @local_group
    elsif @event
      @discount_code.codeable = @event
    end
    if @discount_code.save
      flash[:notice] = t('controllers.discount_codes.saved')
      if @organisation
        redirect "/o/#{@organisation.slug}/discount_codes"
      elsif @activity
        redirect "#{@activity.path}/discount_codes"
      elsif @local_group
        redirect "#{@local_group.path}/discount_codes"
      elsif @event
        redirect "/e/#{@event.slug}/discount_codes"
      end
    else
      erb :'discount_codes/build'
    end
  end

  get '/discount_codes/:discount_code_id/edit' do
    @discount_code = @discount_codes.find(params[:discount_code_id]) || not_found
    erb :'discount_codes/build'
  end

  post '/discount_codes/:discount_code_id/edit' do
    @discount_code = @discount_codes.find(params[:discount_code_id]) || not_found
    if @discount_code.update_attributes(mass_assigning(params[:discount_code], DiscountCode))
      flash[:notice] = t('controllers.discount_codes.saved')
      if @organisation
        redirect "/o/#{@organisation.slug}/discount_codes"
      elsif @activity
        redirect "#{@activity.path}/discount_codes"
      elsif @local_group
        redirect "#{@local_group.path}/discount_codes"
      elsif @event
        redirect "/e/#{@event.slug}/discount_codes"
      end
    else
      erb :'discount_codes/build'
    end
  end

  post '/discount_codes/:discount_code_id/destroy' do
    @discount_code = @discount_codes.find(params[:discount_code_id]) || not_found
    @discount_code.destroy
    if @organisation
      redirect "/o/#{@organisation.slug}/discount_codes"
    elsif @activity
      redirect "#{@activity.path}/discount_codes"
    elsif @local_group
      redirect "#{@local_group.path}/discount_codes"
    elsif @event
      redirect "/e/#{@event.slug}/discount_codes"
    end
  end
end
