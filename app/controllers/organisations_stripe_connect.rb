Dandelion::App.controller do
  # Where Stripe sends people back to: a GET shows the connecting page, which POSTs the code here (stripe_connecting_page!)
  %w[get post].each do |verb|
    send(verb, '/organisations/stripe_connect') do
      sign_in_required!
      unless (@organisation = organisation_from_stripe_connect_oauth_state(params[:state]))
        flash[:error] = t('controllers.organisations_stripe_connect.security_check_failed')
        redirect '/'
      end
      organisation_admins_only!
      if params[:error]
        flash[:error] = params[:error_description] || t('controllers.organisations_stripe_connect.cancelled')
        redirect "#{@organisation.path}/edit#tab-payments"
      end
      stripe_connecting_page!
      begin
        case connect_stripe_account(@organisation, api_key: ENV['STRIPE_SK'], code: params[:code])
        when :connected
          @organisation.check_email_approval_later
          flash[:notice] = t('controllers.organisations_stripe_connect.connected')
        when :already_connected
          flash[:notice] = t('controllers.organisations_stripe_connect.connected')
        else
          flash[:error] = stripe_connect_link_expired_message
        end
      rescue StandardError => e
        ErrorReporting.capture_exception(e)
        flash[:error] = t('controllers.organisations_stripe_connect.organisation_error')
      end
      redirect "#{@organisation.path}/edit#tab-payments"
    end
  end

  post '/organisations/stripe_disconnect' do
    @organisation = Organisation.find(params[:organisation_id]) || not_found
    organisation_admins_only!
    @organisation.set(stripe_connect_json: nil, stripe_account_json: nil)
    redirect "#{@organisation.path}/edit#tab-payments"
  end

  # The same for a member's own account
  %w[get post].each do |verb|
    send(verb, '/o/:slug/stripe_connect') do
      sign_in_required!
      @organisation = organisation_from_params
      unless organisation_from_stripe_connect_oauth_state(params[:state], personal: true) == @organisation
        flash[:error] = t('controllers.organisations_stripe_connect.security_check_failed')
        redirect @organisation.path
      end
      if params[:error]
        flash[:error] = params[:error_description] || t('controllers.organisations_stripe_connect.cancelled')
        redirect @organisation.path
      end
      stripe_connecting_page!
      @organisationship = current_account.organisationships.find_by(organisation: @organisation) || current_account.organisationships.create(organisation: @organisation)
      begin
        if connect_stripe_account(@organisationship, api_key: @organisation.stripe_sk, code: params[:code])
          flash[:notice] = t('controllers.organisations_stripe_connect.connected_to', organisation: @organisation.name)
        else
          flash[:error] = stripe_connect_link_expired_message
        end
      rescue StandardError => e
        ErrorReporting.capture_exception(e)
        flash[:error] = t('controllers.organisations_stripe_connect.account_error')
      end
      redirect @organisation.path
    end
  end

  post '/o/:slug/stripe_disconnect' do
    sign_in_required!
    @organisation = organisation_from_params
    @organisationship = current_account.organisationships.find_by(organisation: @organisation) || not_found
    @organisationship.set(stripe_connect_json: nil, stripe_account_json: nil)
    redirect @organisation.path
  end

  post '/organisations/stripe_connect_webhook' do
    event = stripe_webhook_event(ENV['STRIPE_ENDPOINT_SECRET_CONNECT'])

    if (session = StripeCheckout.paid_session(event))
      @order = Order.find_incomplete_including_deleted(session_id: session.id)
      @order&.complete_or_restore(error_context: { stripe_event_id: event.id })
    end
    200
  end
end
