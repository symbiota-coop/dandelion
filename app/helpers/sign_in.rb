Dandelion::App.helpers do
  # A link in an email, which works until it expires, for anyone the email reaches
  def sign_in_via_link_token
    token = link_token_param.to_s
    account = Account.find_by(link_token: token)

    if account && !Account.link_token_expired?(token)
      account.admin? ? refuse_link_sign_in_for_site_admin : sign_in_from_email(account)
    elsif !current_account
      kick! notice: "That sign in link isn't valid any longer. Please sign in again."
    end
  end

  # A link doesn't sign in a site admin: anyone the email is forwarded to could open it, and a site admin counts as an admin
  # of every organisation and event as well as having the admin pages. They sign in with a password, a provider or a sign
  # in code, and come back to the page. A browser already signed in, as them or anyone else, carries on as it is
  def refuse_link_sign_in_for_site_admin
    return if current_account

    halt 403 if request.xhr?
    flash[:notice] = 'Site admins sign in with a password or a sign in code rather than a link in an email. Sign in to continue.'
    session[:return_to] = path_without_link_token
    redirect '/accounts/sign_in'
  end

  # A sign in code the person asked for, which works once and lets the session change the account's
  # email, password and providers (recently_verified?)
  def sign_in_via_code
    code = params[:sign_in_code].to_s

    if (account = Account.with_sign_in_code(code))
      sign_in_from_email(account, sign_in_code: code)
    elsif current_account
      flash.now[:error] = "That sign in code isn't valid any longer. Please request a new one."
    else
      kick! notice: "That sign in code isn't valid any longer. Please request a new one."
    end
  end

  def sign_in_from_email(account, sign_in_code: nil)
    # Block switching only when the session still belongs to a different live account. Look it up afresh
    # (not the memoized current_account) so a deleted account or a revoked session can't block it
    session_owner = session_account
    return if session_owner && session_owner != account

    kick! notice: "That sign in code isn't valid any longer. Please request a new one." if sign_in_code && !account.redeem_sign_in_code!(sign_in_code)

    account.clear_failed_sign_ins!
    account.sign_ins.create(request: request, skip_increment: %w[unsubscribe give_feedback subscriptions].any? { |p| request.path.include?(p) })
    # Only a code confirms the email here: anyone the email reaches, mail scanners included, can open a link
    undone = confirm_email_of(account, same_browser: account_set_up_in_this_session?(account)) if sign_in_code && !account.email_confirmed?
    # A link to an unconfirmed account opened as a page in a browser that didn't set it up: on the first, sign out the rest,
    # and ask to confirm until they do or say not now. Not a HEAD or XHR request, which can't show the page asking. Not the
    # confirmation link, which mail scanners open, and whose button signs out other browsers anyway (confirm_email_of)
    if !sign_in_code && request.get? && !request.xhr? && !account.email_confirmed? && !request.path.start_with?('/confirm_email/') && !account_set_up_in_this_session?(account)
      ask_to_confirm = account.end_sessions_for_first_email_sign_in! || account.confirm_email_prompt_owed?
    end
    start_session!(account, verified: !sign_in_code.nil?, via_link: sign_in_code.nil?)
    @signed_in_via_email = true
    # A confirmation link keeps working, so a mail scanner opening it first doesn't use it up before the person clicks it:
    # it only shows the button that confirms
    account.generate_link_token! unless request.path.start_with?('/confirm_email/')
    account.send_activation_notification if account.sign_ins_count == 1
    notice = [sign_in_code ? 'Signed in with a sign in code' : 'Signed in via a link', undone].compact.join('. ')
    # Whoever signed up can still sign back in with their password or providers until the email is confirmed, which
    # replaces them (confirm_email_of), so ask now. The session vouches for the link, as at /confirm_email/:link_token
    if ask_to_confirm
      session[:confirming_email] = account.email
      session[:confirm_email_later] = (sign_in_landing_path? && session.delete(:return_to)) || path_without_link_token
      flash[:notice] = notice
      redirect '/accounts/confirm_email'
    end
    if sign_in_landing_path? && (return_to = session.delete(:return_to))
      flash[:notice] = notice if undone
      redirect return_to
    else
      session.delete(:return_to)
      flash.now[:notice] = notice
    end
  end

  # Every sign in goes through here. verified: signed in with a sign in code (recently_verified?).
  # via_link: signed in with a link in an email, which anyone the email reaches can open, so unlike signing up, a password,
  # a provider or a code, it doesn't mark the session as one that set the account up (account_set_up_in_this_session?)
  def start_session!(account, verified: false, via_link: false)
    # Restarting the account's own session (after revoke_sessions!, say) keeps what it was started with
    unless session[:account_id] == account.id.to_s
      session.delete(:verified_at) unless verified
      if via_link
        session.delete(:set_up_account)
      else
        session[:set_up_account] = true
      end
    end
    session[:account_id] = account.id.to_s
    session[:session_token] = account.session_token!
    if verified
      session[:verified_at] = Time.now.to_i
      # A code shows this session gets the account's email, so it counts as having set the account up even when it
      # restarts the account's own session (verification_required!), as when changing the email and confirming it here
      session[:set_up_account] = true
    end
    @current_account = account
  end

  # This session is the account's, and was started by signing up, a password, a provider or a code, not by an emailed link:
  # whoever set the account up, and whoever confirms its email here, are the same person. Sessions from before the
  # marker don't have it, as they could have come from links
  def account_set_up_in_this_session?(account)
    session_account == account && session[:set_up_account] == true
  end

  # Confirms the account's email (Account#confirm_email!), and returns what to tell the person about anything it undid
  def confirm_email_of(account, same_browser:)
    removed_providers = account.confirm_email!(same_browser: same_browser)
    return if same_browser

    notice = 'Your email address was confirmed. It was confirmed in a different browser from the one that set this account up, so we signed out other browsers and replaced its password, API key and calendar key'
    if removed_providers.any?
      them = removed_providers.one? ? 'it' : 'them'
      notice += ". #{removed_providers.to_sentence} had been connected to this account before its email address was confirmed, so we disconnected #{them}. If that was you, connect #{them} again from your account settings"
    end
    "#{notice}."
  end

  # The session's account, while the session carries the account's session_token (revoke_sessions! changes it).
  # Sessions from before session tokens are given one, unless the account has since revoked its sessions.
  # A site admin's session must have been started by a password, a provider or a sign in code (account_set_up_in_this_session?),
  # as a link doesn't sign a site admin in (refuse_link_sign_in_for_site_admin): sessions from links opened before that, or
  # before the marker, and those of an account made a site admin while signed in by a link, are signed out to sign in again
  def session_account
    return unless session[:account_id]

    account = Account.find(session[:account_id])
    account = nil if account&.admin? && session[:set_up_account] != true
    if account && session[:session_token]
      return account if account.session_token && ActiveSupport::SecurityUtils.secure_compare(session[:session_token].to_s, account.session_token)
    elsif account && !account.legacy_sessions_revoked?
      token = account.session_token!
      # A revocation since the account was read sets a new token and legacy_sessions_revoked together: don't adopt that token
      unless Account.and(id: account.id, legacy_sessions_revoked: true).exists?
        session[:session_token] = token
        return account
      end
    end

    %i[account_id session_token verified_at set_up_account].each { |k| session.delete(k) }
    nil
  end

  # Within the last hour, this session signed in with a sign in code sent to the account's email
  def recently_verified?
    current_account && session[:verified_at] && session[:verified_at].to_i > 1.hour.ago.to_i
  end

  # Changing the account's email, password or providers needs recently_verified?, so a session from a link in a
  # forwarded email can't take the account over. Sends a code and comes back
  def verification_required!(return_to:, notice:)
    return if recently_verified?

    sent = current_account.send_sign_in_code
    session[:return_to] = return_to
    flash[:notice] = sent ? "We've emailed you a sign in code to confirm it's you. #{notice}" : RecipientLimit::SIGN_IN_CODE_WITHHELD
    redirect "/accounts/sign_in_code?account_id=#{current_account.id}"
  end

  # Links in emails sent before the rename, and in emails organisers have saved, say sign_in_token
  def link_token_param
    params[:link_token] || params[:sign_in_token]
  end

  # This request's path and query, less the link token that signed it in
  def path_without_link_token
    query = Rack::Utils.build_query(Rack::Utils.parse_query(request.query_string).except('link_token', 'sign_in_token'))
    query.empty? ? request.path : "#{request.path}?#{query}"
  end

  def sign_in_landing_path?
    ['/', '/accounts/sign_in', '/accounts/sign_in_code'].include?(request.path)
  end

  def sign_in_via_api_key
    if (account = Account.find_by(api_key: params[:api_key].to_s))
      @current_account_via_api_key = account
    elsif !current_account
      halt 403
    end
  end

  def sign_in_via_ics_key
    return unless params[:ics_key]

    if (account = Account.find_by(ics_key: params[:ics_key].to_s))
      @current_account_via_ics_key = account
    elsif !current_account
      halt 403
    end
  end
end
