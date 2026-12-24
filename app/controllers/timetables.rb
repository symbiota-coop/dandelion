Dandelion::App.controller do
  get '/g/:slug/timetables/new' do
    @gathering = gathering_from_params
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    @timetable = @gathering.timetables.build
    erb :'timetables/build'
  end

  post '/g/:slug/timetables/new' do
    @gathering = gathering_from_params
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    @timetable = @gathering.timetables.build(mass_assigning(params[:timetable], Timetable))
    @timetable.account = current_account
    if @timetable.save
      redirect "/g/#{@gathering.slug}/timetables/#{@timetable.id}"
    else
      flash.now[:error] = t('controllers.timetables.timetable_save_error_html')
      erb :'timetables/build'
    end
  end

  get '/g/:slug/timetables' do
    @gathering = gathering_from_params
    membership_required!
    erb :'timetables/timetables'
  end

  get '/g/:slug/timetables/:id' do
    @gathering = gathering_from_params
    @membership = @gathering.memberships.find_by(account: current_account)
    @timetable = @gathering.timetables.find(params[:id]) || not_found
    membership_required!
    if request.xhr?
      partial :'timetables/timetable', locals: { timetable: @timetable }
    else
      erb :'timetables/timetable'
    end
  end

  get '/g/:slug/timetables/:id/edit' do
    @gathering = gathering_from_params
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    @timetable = @gathering.timetables.find(params[:id]) || not_found
    erb :'timetables/build'
  end

  post '/g/:slug/timetables/:id/edit' do
    @gathering = gathering_from_params
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    @timetable = @gathering.timetables.find(params[:id]) || not_found
    if @timetable.update_attributes(mass_assigning(params[:timetable], Timetable))
      redirect "/g/#{@gathering.slug}/timetables/#{@timetable.id}"
    else
      flash.now[:error] = t('controllers.timetables.timetable_save_error_html')
      erb :'timetables/build'
    end
  end

  post '/g/:slug/timetables/:id/destroy' do
    @gathering = gathering_from_params
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    @timetable = @gathering.timetables.find(params[:id]) || not_found
    @timetable.destroy
    redirect "/g/#{@gathering.slug}/timetables"
  end

  post '/g/:slug/spaces/order' do
    @gathering = gathering_from_params
    @timetable = @gathering.timetables.find(params[:timetable_id]) || not_found
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    # Ids that aren't the timetable's are ignored
    Array(params[:space_ids]).each_with_index do |space_id, i|
      @timetable.spaces.find(space_id)&.set(o: i)
    end
    200
  end

  post '/g/:slug/spaces/create' do
    @gathering = gathering_from_params
    @timetable = @gathering.timetables.find(params[:timetable_id]) || not_found
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    space = Space.new(name: params[:name], timetable: @timetable)
    halt 422, space.errors.full_messages.to_sentence unless space.save
    200
  end

  post '/g/:slug/spaces/:id/destroy' do
    @gathering = gathering_from_params
    @space = @gathering.spaces.find(params[:id]) || not_found
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    @space.destroy
    200
  end

  post '/g/:slug/tslots/order' do
    @gathering = gathering_from_params
    @timetable = @gathering.timetables.find(params[:timetable_id]) || not_found
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    # Ids that aren't the timetable's are ignored
    Array(params[:tslot_ids]).each_with_index do |tslot_id, i|
      @timetable.tslots.find(tslot_id)&.set(o: i)
    end
    200
  end

  post '/g/:slug/tslots/create' do
    @gathering = gathering_from_params
    @timetable = @gathering.timetables.find(params[:timetable_id]) || not_found
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    tslot = Tslot.new(name: params[:name], timetable: @timetable)
    halt 422, tslot.errors.full_messages.to_sentence unless tslot.save
    200
  end

  post '/g/:slug/tslots/:id/destroy' do
    @gathering = gathering_from_params
    @tslot = @gathering.tslots.find(params[:id]) || not_found
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    @tslot.destroy
    200
  end

  post '/g/:slug/tactivities/create' do
    @gathering = gathering_from_params
    @timetable = @gathering.timetables.find(params[:timetable_id]) || not_found
    membership_required!
    @tactivity = Tactivity.new(tactivity_params(@timetable))
    @tactivity.timetable = @timetable
    @tactivity.account = current_account
    if @tactivity.save
      redirect back
    else
      flash.now[:error] = t('controllers.timetables.tactivity_create_error')
      erb :'timetables/timetables'
    end
  end

  get '/g/:slug/tactivities/:id' do
    @gathering = gathering_from_params
    @membership = @gathering.memberships.find_by(account: current_account)
    @tactivity = @gathering.tactivities.find(params[:id]) || not_found
    @timetable = @tactivity.timetable
    membership_required!
    erb :'timetables/tactivity'
  end

  get '/g/:slug/tactivities/:id/edit' do
    @gathering = gathering_from_params
    @tactivity = @gathering.tactivities.find(params[:id]) || not_found
    membership_required!
    request.xhr? ? partial(:modal_content, locals: { title: @tactivity.name, form: :'timetables/tactivity_form' }) : erb(:'timetables/tactivity_build')
  end

  post '/g/:slug/tactivities/:id/edit' do
    @gathering = gathering_from_params
    @tactivity = @gathering.tactivities.find(params[:id]) || not_found
    membership_required!
    if @tactivity.update_attributes(tactivity_params(@tactivity.timetable))
      redirect "/g/#{@gathering.slug}/timetables/#{@tactivity.timetable_id}"
    else
      flash.now[:error] = t('controllers.timetables.tactivity_save_error')
      erb :'timetables/tactivity_build'
    end
  end

  post '/g/:slug/tactivities/:id/destroy' do
    @gathering = gathering_from_params
    @tactivity = @gathering.tactivities.find(params[:id]) || not_found
    @membership = @gathering.memberships.find_by(account: current_account)
    gathering_admins_only!
    @tactivity.destroy
    redirect "/g/#{@gathering.slug}/timetables/#{@tactivity.timetable_id}"
  end

  post '/g/:slug/tactivities/:id/schedule' do
    @gathering = gathering_from_params
    @tactivity = @gathering.tactivities.find(params[:id]) || not_found
    @membership = @gathering.memberships.find_by(account: current_account)
    membership_required! unless gathering_admin?
    halt 403 unless gathering_admin? || @tactivity.timetable.scheduling_by_all
    @tactivity.tslot_id = params[:tslot_id]
    @tactivity.space_id = params[:space_id]
    @tactivity.scheduled_by = current_account
    # A slot that's taken, or another timetable's
    halt 422 unless @tactivity.save
    @tactivity.notifications.and(:type.in => %w[scheduled_tactivity unscheduled_tactivity]).destroy_all
    @tactivity.notifications.create! circle: @gathering, type: 'scheduled_tactivity' if @tactivity.timetable.scheduling_by_all
    200
  end

  post '/g/:slug/tactivities/:id/unschedule' do
    @gathering = gathering_from_params
    @tactivity = @gathering.tactivities.find(params[:id]) || not_found
    @membership = @gathering.memberships.find_by(account: current_account)
    membership_required! unless gathering_admin?
    halt 403 unless gathering_admin? || @tactivity.timetable.scheduling_by_all
    @tactivity.tslot_id = nil
    @tactivity.space_id = nil
    @tactivity.scheduled_by = current_account
    @tactivity.save!
    @tactivity.notifications.and(:type.in => %w[scheduled_tactivity unscheduled_tactivity]).destroy_all
    @tactivity.notifications.create! circle: @gathering, type: 'unscheduled_tactivity' if @tactivity.timetable.scheduling_by_all
    if request.xhr?
      200
    else
      redirect back
    end
  end

  get '/g/:slug/tactivities/:id/attendees' do
    @gathering = gathering_from_params
    @tactivity = @gathering.tactivities.find(params[:id]) || not_found
    membership_required!
    partial :'timetables/attendees', locals: { tactivity: @tactivity }
  end

  post '/g/:slug/tactivities/:id/attend' do
    @gathering = gathering_from_params
    @tactivity = @gathering.tactivities.find(params[:id]) || not_found
    membership_required!
    @tactivity.attendances.create account: current_account # rubocop:disable Dandelion/UncheckedSave -- fails only if they're already going
    request.xhr? ? 200 : redirect(back)
  end

  post '/g/:slug/tactivities/:id/unattend' do
    @gathering = gathering_from_params
    @tactivity = @gathering.tactivities.find(params[:id]) || not_found
    membership_required!
    @tactivity.attendances.find_by(account: current_account)&.destroy
    request.xhr? ? 200 : redirect(back)
  end
end
