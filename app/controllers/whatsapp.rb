Dandelion::App.controller do
  get '/whatsapp' do
    verify_token = ENV['WHATSAPP_VERIFY_TOKEN']
    halt 403 unless verify_token.present? && ActiveSupport::SecurityUtils.secure_compare(params[:'hub.verify_token'].to_s, verify_token)
    content_type 'text/plain'
    params[:'hub.challenge'].to_s
  end

  post '/whatsapp' do
    payload = request.body.read
    signature = request.env['HTTP_X_HUB_SIGNATURE_256'].to_s
    app_secret = ENV['WHATSAPP_APP_SECRET']
    halt 403 unless app_secret.present? && signature.start_with?('sha256=')

    expected = OpenSSL::HMAC.hexdigest('sha256', app_secret, payload)
    provided = signature.delete_prefix('sha256=')
    halt 403 unless ActiveSupport::SecurityUtils.secure_compare(expected, provided)

    body = JSON.parse(payload)
    message = body.dig('entry', 0, 'changes', 0, 'value', 'messages', 0)
    halt 200 unless message && message['type'] == 'audio'

    # only allow transcription if the message is from an admin account
    account = Account.find_by(phone: "+#{message['from']}")
    halt 200 unless account&.admin?
    halt 200 unless message.dig('audio', 'id').to_s.match?(/\A\d+\z/)

    # Meta retries the webhook if we answer slowly, with the same wamid: WhatsappVoiceNote turns a repeat away unless
    # an earlier delivery failed (and raised)
    WhatsappVoiceNote.new(message).process
    200
  end
end
