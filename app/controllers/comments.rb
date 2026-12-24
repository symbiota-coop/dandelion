Dandelion::App.controller do
  post '/inbound/:id' do
    received_email = EmailReceiver.receive(request)
    halt 401 unless received_email
    _mail, _html, plain_text, envelope_sender = received_email
    halt 401 unless envelope_sender

    @post = Post.find(params[:id]) || not_found
    @commentable = @post.commentable
    account = Account.find_by(email: envelope_sender) || not_found
    halt 403 unless commentable_viewer?(@commentable, account)

    unless account.block_reply_by_email
      # rubocop:disable Dandelion/UncheckedSave -- Mailgun's webhook: no one to tell, and an error would have it try again
      @post.comments.create account: account, body: plain_text, via_email: true
      # rubocop:enable Dandelion/UncheckedSave
    end
    200
  end

  get '/commentable' do
    halt 403 unless Post.commentable_types.include?(params[:commentable_type])
    @commentable = params[:commentable_type].constantize.find(params[:commentable_id]) || not_found
    commentable_viewers_only!
    partial :'comments/commentable', locals: { commentable: @commentable }
  end

  get '/chat' do
    halt 403 unless Post.commentable_types.include?(params[:commentable_type])
    @commentable = params[:commentable_type].constantize.find(params[:commentable_id]) || not_found
    commentable_viewers_only!
    partial :'comments/chat', locals: { commentable: @commentable }
  end

  post '/comment' do
    sign_in_required!
    halt 403 unless Post.commentable_types.include?(params[:comment][:commentable_type])
    @commentable = params[:comment][:commentable_type].constantize.find(params[:comment][:commentable_id]) || not_found
    commentable_viewers_only!
    comment_params = params[:comment].dup
    subject = comment_params.delete(:subject)
    force_param = comment_params.delete(:force)
    post_id = comment_params[:post_id]
    @comment = @commentable.comments.build(mass_assigning(comment_params, Comment))
    @comment.post = @commentable.posts.find(post_id) || not_found if post_id
    @comment.account = current_account
    @comment.force = true if @comment.allow_force?(current_account) && force_param.present?
    if @comment.chat?
      # A blank chat comment fails validation, so it doesn't make the discussion post
      @comment.post ||= @commentable.discussion_post!(current_account) if @comment.body
    elsif !@comment.post
      @post = @commentable.posts.create!(account: current_account, subject: subject)
      @comment.post = @post
    end
    if @comment.save
      if request.xhr?
        200
      else
        redirect(params[:from_homepage] ? '/' : @comment.post.url)
      end
    else
      @post.destroy if @post
      request.xhr? ? 200 : redirect(back)
    end
  end

  post '/comments/:id/edit' do
    sign_in_required!
    @comment = Comment.find(params[:id]) || not_found
    @commentable = @comment.commentable
    own_comment_or_admin_only!
    halt 400 if @comment.chat? && !params[:body]
    @comment.set(body: params[:body])
    200
  end

  post '/comments/:id/file' do
    sign_in_required!
    @comment = Comment.find(params[:id]) || not_found
    @commentable = @comment.commentable
    halt 403 unless @comment.account.id == current_account.id
    commentable_viewers_only!
    @comment.file = params[:file]
    if @comment.save
      redirect back
    else
      flash[:error] = @comment.errors.full_messages.to_sentence
      redirect back
    end
  end

  post '/comments/:id/file/destroy' do
    sign_in_required!
    @comment = Comment.find(params[:id]) || not_found
    @commentable = @comment.commentable
    halt 403 unless @comment.account.id == current_account.id
    commentable_viewers_only!
    @comment.file = nil
    @comment.save!
    redirect back
  end

  post '/comments/:id/destroy' do
    sign_in_required!
    @comment = Comment.find(params[:id]) || not_found
    @commentable = @comment.commentable
    own_comment_or_admin_only!
    if @comment.first_in_post?
      @comment.post.destroy
    else
      @comment.destroy
    end
    request.xhr? ? 200 : redirect(back)
  end

  get '/comments/:id/reactions' do
    @comment = Comment.find(params[:id]) || not_found
    @commentable = @comment.commentable
    commentable_viewers_only!
    partial :'comments/comment_reactions', locals: { comment: @comment }
  end

  get '/comments/:id/read_receipts' do
    @comment = Comment.find(params[:id]) || not_found
    @commentable = @comment.commentable
    commentable_viewers_only!
    partial :'comments/read_receipts', locals: { comment: @comment }
  end

  post '/comments/:id/react' do
    sign_in_required!
    @comment = Comment.find(params[:id]) || not_found
    @commentable = @comment.commentable
    commentable_viewers_only!
    @comment.comment_reactions.create account: current_account, body: params[:body] # rubocop:disable Dandelion/UncheckedSave -- a second reaction is a double click, and the first stands
    200
  end

  post '/comments/:id/unreact' do
    sign_in_required!
    @comment = Comment.find(params[:id]) || not_found
    @commentable = @comment.commentable
    commentable_viewers_only!
    @comment.comment_reactions.find_by(account: current_account)&.destroy
    200
  end

  post '/comments/:id/send' do
    sign_in_required!
    @comment = Comment.find(params[:id]) || not_found
    @commentable = @comment.commentable
    halt 403 unless comment_admin?(@comment)
    @comment.send_comment
    redirect back
  end

  get '/posts/:id' do
    @post = Post.find(params[:id]) || not_found
    @commentable = @post.commentable
    commentable_viewers_only!
    partial :'comments/post', locals: { post: @post }
  end

  # Comment emails link here, with the recipient's unsubscribe token (Account#unsubscribe_token_for)
  %w[get post].each do |verb|
    send(verb, '/posts/:id/unsubscribe') do
      @post = Post.find(params[:id]) || not_found
      account = Account.from_unsubscribe_token(@post, params[:token]) || current_account || sign_in_required!
      @commentable = @post.commentable
      confirm_by_post!(t('controllers.comments.unsubscribe_question', email: account.email), button: t('controllers.comments.unsubscribe_button'), cancel_path: @post.url, hidden: { token: params[:token] }.compact)
      @post.subscriptions.find_by(account: account)&.destroy
      flash[:notice] = t('controllers.comments.unsubscribed')
      # Someone here by the token alone isn't signed in, so can't see the post
      redirect current_account ? @post.url : '/'
    end
  end

  get '/posts/:id/post_replies' do
    @post = Post.find(params[:id]) || not_found
    @commentable = @post.commentable
    commentable_viewers_only!
    partial :'comments/replies', locals: { post: @post }
  end

  get '/comments/:id/voptions' do
    @comment = Comment.find(params[:id]) || not_found
    @commentable = @comment.commentable
    commentable_viewers_only!
    partial :'comments/voptions', locals: { comment: @comment }
  end

  post '/voptions/create' do
    sign_in_required!
    @comment = Comment.find(params[:comment_id]) || not_found
    @commentable = @comment.commentable
    commentable_viewers_only!
    halt 403 unless @comment.account_id == current_account.id
    @comment.voptions.create!(account: current_account, text: params[:text])
    200
  end

  post '/voptions/:id/vote' do
    sign_in_required!
    @voption = Voption.find(params[:id]) || not_found
    @commentable = @voption.comment.commentable
    commentable_viewers_only!
    if params[:vote]
      @voption.votes.find_or_create_by!(account: current_account)
    else
      @voption.votes.find_by(account: current_account)&.destroy
    end
    200
  end

  post '/voptions/:id/destroy' do
    sign_in_required!
    @voption = Voption.find(params[:id]) || not_found
    @commentable = @voption.comment.commentable
    commentable_viewers_only!
    halt 403 unless @voption.removable_by?(current_account)
    @voption.destroy
    200
  end

  post '/subscriptions/create' do
    sign_in_required!
    @post = Post.find(params[:post_id]) || not_found
    @commentable = @post.commentable
    commentable_viewers_only!
    @post.subscriptions.create(account: current_account) # rubocop:disable Dandelion/UncheckedSave -- fails only if they already subscribe
    200
  end

  post '/subscriptions/:id/unsubscribe' do
    sign_in_required!
    @subscription = Subscription.find(params[:id]) || not_found
    halt 403 unless @subscription.account.id == current_account.id
    @subscription.destroy
    200
  end
end
