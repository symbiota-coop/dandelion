module AccountAtproto
  extend ActiveSupport::Concern

  def atproto_handle
    provider_links.find_by(provider: 'Bluesky')&.omniauth_hash&.dig('info', 'handle')
  end

  def atproto_posts
    return unless atproto_handle

    client = AtprotoClient.new
    feed_data = client.get_author_feed(atproto_handle, limit: 25)

    feed_data['feed'] || []
  rescue Faraday::Error
    nil
  rescue StandardError => e
    # A response not shaped as expected: the profile page goes on without the posts
    ErrorReporting.capture_exception(e, context: { atproto_handle: atproto_handle })
    nil
  end

  def atproto_links
    posts = atproto_posts
    return unless posts

    links = []
    posts.each do |item|
      post = item['post']
      record = post['record']
      next unless record

      # Check for external embeds (posts that embed external URLs)
      embed = post['embed']
      next unless embed && embed['$type'] == 'app.bsky.embed.external#view'
      next unless embed['external']

      external = embed['external']
      # Only require URL, image is optional. The post's author sets both, and the AppView doesn't check their scheme,
      # so a javascript: URL would run on our origin when the card is clicked
      next unless HttpUrl.valid?(external['uri'])

      link_data = {
        'url' => external['uri'],
        'title' => external['title'] || HttpUrl.host(external['uri']),
        'description' => external['description'],
        'image' => (external['thumb'] if HttpUrl.valid?(external['thumb'])),
        'hash' => post['uri'].split('/').last, # Use post URI as identifier
        'timestamp' => Time.parse(record['createdAt']).to_i * 1000 # Convert to milliseconds
      }
      links << link_data
    end

    links.uniq { |l| l['url'] }.sort_by { |l| -l['timestamp'] }
  rescue StandardError => e
    # A post not shaped as expected
    ErrorReporting.capture_exception(e)
    nil
  end
end
