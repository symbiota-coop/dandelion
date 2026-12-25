Dandelion::App.controller do
  before do
    @owner = owner_admins_only!
    @discount_codes = @owner.discount_codes
  end

  get '/discount_codes/new' do
    @discount_code = DiscountCode.new
    # An activity or local group has no currency of its own
    @discount_code.fixed_discount_currency = case @owner
                                             when Activity, LocalGroup then @owner.organisation.currency
                                             else @owner.currency
                                             end
    erb :'discount_codes/build'
  end

  post '/discount_codes/new' do
    @discount_code = DiscountCode.new(mass_assigning(params[:discount_code], DiscountCode))
    @discount_code.account = current_account
    @discount_code.codeable = @owner
    if @discount_code.save
      flash[:notice] = t('controllers.discount_codes.saved')
      redirect "#{@owner.path}/discount_codes"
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
      redirect "#{@owner.path}/discount_codes"
    else
      erb :'discount_codes/build'
    end
  end

  post '/discount_codes/:discount_code_id/destroy' do
    @discount_code = @discount_codes.find(params[:discount_code_id]) || not_found
    @discount_code.destroy
    redirect "#{@owner.path}/discount_codes"
  end
end
