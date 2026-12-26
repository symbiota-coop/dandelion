Dandelion::App.controller do
  get '/points/:model/:id' do
    decrypted = decrypt_map_id(params[:id])
    halt 400 unless decrypted
    halt 400 unless decrypted[:model_name] == params[:model]
    halt 400 unless %w[Account ActivityApplication Event Gathering Organisation Organisationship PrivateSession].include?(decrypted[:model_name])

    object = decrypted[:model_name].constantize.find(decrypted[:id]) || not_found

    # An application is on its activity's applications map, for the activity's admins: at the location given on its form,
    # or else as for a person
    halt 403 if object.is_a?(ActivityApplication) && !activity_admin?(object.activity)
    given = object.is_a?(ActivityApplication) && object.given_coordinates

    # A person, or the person an application or membership is of: only if their location is public and so is their
    # profile (a private profile is visible only to its own account), and a person also if it's shared with the viewer
    # in a gathering (location_point_viewable?)
    account = decrypted[:model_name] == 'Account' ? object : (object.account if %w[ActivityApplication Organisationship].include?(decrypted[:model_name]))
    halt 403 if account && !given && !location_point_viewable?(account, in_gatherings: decrypted[:model_name] == 'Account')

    # Only listed private sessions are on the map, and secret ones on their creator's (My private sessions)
    not_found if object.is_a?(PrivateSession) && object.secret && object.account_id != current_account&.id

    partial :"points/#{decrypted[:model_name].underscore}", object: object
  end

  # The accounts in an organisation, activity or local group, for the maps on its pages: how many are in each cell
  get '/map', provides: :json do
    accounts = if params[:organisation_id]
                 organisation = Organisation.find(params[:organisation_id]) || not_found
                 Account.and(organisation_ids_public_cache: organisation.id)
               elsif params[:activity_id]
                 activity = Activity.find(params[:activity_id]) || not_found
                 Account.and(:id.in => activity.activityships.and(hide_membership: false).pluck(:account_id))
               elsif params[:local_group_id]
                 local_group = LocalGroup.find(params[:local_group_id]) || not_found
                 Account.and(:id.in => local_group.local_groupships.and(hide_membership: false).pluck(:account_id))
               else
                 not_found
               end
    # Only those whose location is public and whose profile isn't private: anyone can ask, and an admin can add anyone
    # by email as a follower, so a cell of one would be where that person lives. The same for every viewer, their own
    # included, so the counts don't depend on who's looking
    account_cells_map_json(accounts.location_shown_to(nil))
  end

  get '/map/trigger' do
    200
  end

  get '/map/home' do
    partial :'maps/map', locals: { url: '/events', fill_screen: true, start_on_interaction: false }
  end
end
