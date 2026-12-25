# A site admin's WhatsApp voice note (POST /whatsapp): downloaded from Meta's Graph API, transcribed and tidied
# (OpenRouter), and sent back to them in pieces WhatsApp takes.
#
# Meta retries the webhook when we answer slowly, with the same message id (wamid), so a delivery claims its wamid
# before the work and a repeat is turned away while the claim stands. A delivery that fails partway releases its claim
# and raises, so the error is reported and Meta's retry can try again. If the failure came after some pieces were sent,
# the retry sends the whole transcript again: duplicate numbered pieces are better than a transcript that never arrives
class WhatsappVoiceNote
  CLAIM_TTL = 48.hours
  CHUNK_LENGTH = 2048
  GRAPH_URL = 'https://graph.facebook.com/v21.0'.freeze
  CLEANUP_PROMPT = 'Produce a verbatim version of this transcript, just with filler words removed and paragraph breaks ' \
                   'added where appropriate. Do not add any text to the beginning or end.'.freeze

  class << self
    attr_writer :claims

    # Where wamids are claimed: Redis, when there is one (tests use a MemoryStore)
    def claims
      @claims ||= (RedisCache.store if ENV['REDIS_URL'].present?)
    end
  end

  attr_reader :message

  def initialize(message)
    @message = message
  end

  def wamid
    message['id']
  end

  # Transcribes the note and sends it back; false, doing nothing, if another delivery of it has claimed it
  def process
    return false unless claim

    begin
      send_text(transcript)
    rescue StandardError
      release
      raise
    end
    true
  end

  def self.chunks(text)
    chunks = []
    current_chunk = ''
    text.split(/\n\n+/).each do |paragraph|
      if current_chunk.empty?
        current_chunk = paragraph
      elsif (current_chunk + "\n\n" + paragraph).length <= CHUNK_LENGTH
        current_chunk += "\n\n" + paragraph
      else
        chunks << current_chunk
        current_chunk = paragraph
      end

      # if paragraph itself is too long, split on words
      next if current_chunk.length <= CHUNK_LENGTH

      current_chunk = ''
      paragraph.split(/ +/).each do |word|
        if (current_chunk + ' ' + word).length <= CHUNK_LENGTH
          current_chunk += (current_chunk.empty? ? '' : ' ') + word
        else
          chunks << current_chunk
          current_chunk = word
        end
      end
    end
    chunks << current_chunk unless current_chunk.empty?
    chunks
  end

  private

  def claim_key
    "whatsapp/webhook/wamid/#{wamid}"
  end

  def claim
    return true unless wamid.present? && self.class.claims

    self.class.claims.write(claim_key, '1', expires_in: CLAIM_TTL, unless_exist: true)
  end

  def release
    self.class.claims.delete(claim_key) if wamid.present? && self.class.claims
  end

  def http_client
    # Meta waits on the webhook, and retries one that's slow, so the Graph API gets seconds (the http gem's default is to wait forever)
    @http_client ||= HTTP.timeout(connect: 5, write: 10, read: 15).auth("Bearer #{ENV['WHATSAPP_ACCESS_TOKEN']}")
  end

  def audio_bytes
    media_download_url = JSON.parse(http_client.get("#{GRAPH_URL}/#{message['audio']['id']}").body)['url']
    http_client.get(media_download_url).body.to_s
  end

  def transcript
    text = OpenRouter.transcribe(audio_bytes, format: 'ogg')
    raise 'WhatsApp transcription failed: blank result' if text.blank?

    text = OpenRouter.chat("#{CLEANUP_PROMPT}\n\n#{text}")
    raise 'WhatsApp transcript cleanup returned blank' if text.blank?

    text
  end

  def send_text(text)
    chunks = self.class.chunks(text)
    chunks.each_with_index do |chunk, index|
      response = http_client.post("#{GRAPH_URL}/#{ENV['WHATSAPP_PHONE_NUMBER_ID']}/messages", json: {
                                    messaging_product: 'whatsapp',
                                    to: message['from'],
                                    type: 'text',
                                    text: { body: chunks.size > 1 ? "#{chunk} (#{index + 1}/#{chunks.size})" : chunk }
                                  })
      raise "WhatsApp message send failed: HTTP #{response.status}" unless response.status.success?
    end
  end
end
