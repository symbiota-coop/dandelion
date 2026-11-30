Dandelion::App.helpers do
  # The Stripe event this request carries, checked against endpoint_secret. A request with no secret to check it
  # against, a bad signature or a body that isn't JSON halts with a 200, so Stripe doesn't retry it
  def stripe_webhook_event(endpoint_secret)
    halt 200 if endpoint_secret.blank?

    Stripe::Webhook.construct_event(request.body.read, request.env['HTTP_STRIPE_SIGNATURE'], endpoint_secret)
  rescue Stripe::SignatureVerificationError, JSON::ParserError => e
    ErrorReporting.capture_exception(e)
    halt 200
  end
end
