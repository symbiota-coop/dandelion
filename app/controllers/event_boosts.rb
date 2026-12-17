Dandelion::App.controller do
  get '/e/:slug/boosts' do
    @event = event_from_params
    event_admins_only!

    @event_boosts = @event.event_boosts.and(:payment_completed => true).order('created_at desc').includes(:account).to_a
    currency = @event.currency_or_default
    @min_hourly_boost = EventBoost.minimum_hourly_amount(currency)

    @event_boost = @event.event_boosts.build(
      account: current_account,
      start_time: Time.zone.now.beginning_of_hour + 1.hour,
      hours: 1,
      hourly_amount: @min_hourly_boost,
      currency: currency
    )

    slot_starts = []
    @event_boosts.each do |boost|
      t = boost.start_time.beginning_of_hour
      while t < boost.end_time
        slot_starts << t
        t += 1.hour
      end
    end
    @paid_boost_hour_slots = EventBoost.pool_hour_stats_for(@event, slot_starts.uniq.sort)

    erb :'event_boosts/boosts'
  end

  post '/e/:slug/boosts', provides: :json do
    @event = event_from_params
    event_admins_only!

    @event_boost = @event.event_boosts.new(
      mass_assigning(params[:event_boost], EventBoost).merge(account: current_account)
    )

    halt 400, { error: @event_boost.errors.full_messages.first }.to_json unless @event_boost.save

    session = Stripe::Checkout::Session.create({
                                                 customer_email: current_account.email,
                                                 locale: Translation.stripe_checkout_locale,
                                                 success_url: "#{ENV['BASE_URI']}/e/#{@event.slug}/boosts?thanks=1",
                                                 cancel_url: "#{ENV['BASE_URI']}/e/#{@event.slug}/boosts?cancelled=1",
                                                 line_items: [{
                                                   name: t('controllers.event_boosts.line_item_name', name: @event.name),
                                                   description: t('controllers.event_boosts.line_item_description', hours: @event_boost.hours, amount: Money.new((@event_boost.hourly_amount * 100).round, @event_boost.currency).format(no_cents_if_whole: true), start_time: @event_boost.start_time),
                                                   amount: (@event_boost.total_amount * 100).round,
                                                   currency: @event_boost.currency,
                                                   quantity: 1
                                                 }],
                                                 payment_intent_data: {
                                                   metadata: {
                                                     de_contribution_type: 'event_boost',
                                                     de_event_id: @event_boost.event_id.to_s,
                                                     de_event_boost_id: @event_boost.id.to_s,
                                                     de_account_id: @event_boost.account_id.to_s
                                                   }
                                                 }
                                               }, StripeOpts.call)

    @event_boost.update_attributes!(session_id: session.id, payment_intent: session.payment_intent)

    { session_id: session.id }.to_json
  rescue StandardError => e
    ErrorReporting.capture_exception(e)
    @event_boost.destroy if @event_boost&.persisted? && @event_boost.session_id.blank? && !@event_boost.payment_completed?
    halt 400, { error: t('controllers.event_boosts.error_creating') }.to_json
  end

  post '/event_boosts/stripe_webhook' do
    stripe_event = stripe_webhook_event(ENV['STRIPE_ENDPOINT_SECRET_EVENT_BOOSTS'])

    if (session = StripeCheckout.paid_session(stripe_event))
      # Claimed atomically, so concurrent deliveries complete it once
      if (event_boost = EventBoost.and(session_id: session.id, payment_completed: false)
                                  .find_one_and_update({ '$set' => { payment_completed: true, updated_at: Time.now } }, return_document: :after))
        event_boost.send_admin_notification
      end
    end

    halt 200
  end
end
