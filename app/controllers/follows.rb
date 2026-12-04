Dandelion::App.controller do
  get '/follow/:username' do
    sign_in_required!
    @account = account_from_params
    request.xhr? ? (partial :'accounts/follow', locals: { account: @account, btn_class: params[:btn_class] }) : redirect("/u/#{@account.username}")
  end

  post '/follow/:username' do
    sign_in_required!
    @account = account_from_params
    case params[:f]
    when 'unfollow'
      current_account.follows_as_follower.find_by(followee: @account).try(:destroy)
    when 'follow'
      current_account.follows_as_follower.find_or_create_by(followee: @account)
    end
    request.xhr? ? 200 : redirect("/u/#{@account.username}")
  end

  get '/follow/starred/:id' do
    sign_in_required!
    follow = current_account.follows_as_follower.find(params[:id]) || not_found
    partial :'accounts/star', locals: { follow: follow, btn_class: params[:btn_class] }
  end

  post '/follow/star/:id' do
    sign_in_required!
    follow = current_account.follows_as_follower.find(params[:id]) || not_found
    follow.set(starred: true)
    200
  end

  post '/follow/unstar/:id' do
    sign_in_required!
    follow = current_account.follows_as_follower.find(params[:id]) || not_found
    follow.set(starred: false)
    200
  end
end
