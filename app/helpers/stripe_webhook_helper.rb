Dandelion::App.helpers do
  # The Stripe event this request carries, checked against the endpoint secrets: a webhook that two Stripe accounts send
  # to (StripePlatform.connect_endpoint_secrets) has one for each. A request with no secret to check it against, a
  # signature none of them made or a body that isn't JSON halts with a 200, so Stripe doesn't retry it
  def stripe_webhook_event(*endpoint_secrets)
    endpoint_secrets = endpoint_secrets.compact_blank
    halt 200 if endpoint_secrets.empty?

    payload = request.body.read
    endpoint_secrets.each_with_index do |endpoint_secret, i|
      return Stripe::Webhook.construct_event(payload, request.env['HTTP_STRIPE_SIGNATURE'], endpoint_secret)
    rescue Stripe::SignatureVerificationError
      raise if i == endpoint_secrets.length - 1
    end
  rescue Stripe::SignatureVerificationError, JSON::ParserError => e
    ErrorReporting.capture_exception(e)
    halt 200
  end
end
