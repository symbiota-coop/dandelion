Dandelion::App.controller do
  get '/organisations/stripe_connect' do
    sign_in_required!
    unless (@organisation = organisation_from_stripe_connect_oauth_state(params[:state]))
      flash[:error] = t('controllers.organisations_stripe_connect.security_check_failed')
      redirect '/'
    end
    organisation_admins_only!
    if params[:error]
      flash[:error] = params[:error_description] || t('controllers.organisations_stripe_connect.cancelled')
      redirect "/o/#{@organisation.slug}/edit#tab-payments"
    end
    begin
      stripe_connect_json = stripe_connect_token_exchange(client_secret: StripePlatform.secret_key(StripePlatform.connecting), code: params[:code])
      if stripe_connect_json
        stripe_user_id = JSON.parse(stripe_connect_json).fetch('stripe_user_id')
        platform = StripePlatform.connecting
        stripe_account_json = Stripe::Account.retrieve(stripe_user_id, StripePlatform.opts(platform)).to_json
        @organisation.set(stripe_connect_json: stripe_connect_json, stripe_account_json: stripe_account_json, stripe_platform: platform)
        flash[:notice] = t('controllers.organisations_stripe_connect.connected')
      else
        flash[:error] = stripe_connect_link_expired_message
      end
    rescue StandardError => e
      ErrorReporting.capture_exception(e)
      flash[:error] = t('controllers.organisations_stripe_connect.organisation_error')
    end
    redirect "/o/#{@organisation.slug}/edit#tab-payments"
  end

  post '/organisations/stripe_disconnect' do
    @organisation = Organisation.find(params[:organisation_id]) || not_found
    organisation_admins_only!
    @organisation.set(stripe_connect_json: nil, stripe_account_json: nil, stripe_platform: nil)
    redirect "/o/#{@organisation.slug}/edit#tab-payments"
  end

  get '/o/:slug/stripe_connect' do
    sign_in_required!
    @organisation = organisation_from_params
    unless organisation_from_stripe_connect_oauth_state(params[:state], personal: true) == @organisation
      flash[:error] = t('controllers.organisations_stripe_connect.security_check_failed')
      redirect "/o/#{@organisation.slug}"
    end
    @organisationship = current_account.organisationships.find_by(organisation: @organisation) || current_account.organisationships.create(organisation: @organisation)
    if params[:error]
      flash[:error] = params[:error_description] || t('controllers.organisations_stripe_connect.cancelled')
      redirect "/o/#{@organisation.slug}"
    end
    begin
      stripe_connect_json = stripe_connect_token_exchange(client_secret: @organisation.stripe_sk, code: params[:code])
      if stripe_connect_json
        stripe_user_id = JSON.parse(stripe_connect_json).fetch('stripe_user_id')
        stripe_account_json = Stripe::Account.retrieve(stripe_user_id, StripeOpts.call(api_key: @organisation.stripe_sk)).to_json
        @organisationship.set(stripe_connect_json: stripe_connect_json, stripe_account_json: stripe_account_json)
        flash[:notice] = t('controllers.organisations_stripe_connect.connected_to', organisation: @organisation.name)
      else
        flash[:error] = stripe_connect_link_expired_message
      end
    rescue StandardError => e
      ErrorReporting.capture_exception(e)
      flash[:error] = t('controllers.organisations_stripe_connect.account_error')
    end
    redirect "/o/#{@organisation.slug}"
  end

  post '/o/:slug/stripe_disconnect' do
    sign_in_required!
    @organisation = organisation_from_params
    @organisationship = current_account.organisationships.find_by(organisation: @organisation) || not_found
    @organisationship.set(stripe_connect_json: nil, stripe_account_json: nil)
    redirect "/o/#{@organisation.slug}"
  end

  post '/organisations/stripe_connect_webhook' do
    event = stripe_webhook_event(*StripePlatform.connect_endpoint_secrets)

    if (session = StripeCheckout.paid_session(event))
      @order = Order.find_incomplete_including_deleted(session_id: session.id)
      @order&.complete_or_restore(error_context: { stripe_event_id: event.id })
    end
    200
  end
end
