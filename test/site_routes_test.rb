require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")

# The site's routes that answer programs and pagelets, or refuse forged requests: health checks, error pages, MCP
# sessions, icons, QR codes, book and film links, maps and their popups, uploads, YouTube thumbnails, the Stripe row
# splitter, and who may send feedback and questions, claim referral rewards, mark their messages and notifications
# checked and search their network
class SiteRoutesTest < ActiveSupport::TestCase
  include Rack::Test::Methods

  XHR = { 'HTTP_X_REQUESTED_WITH' => 'XMLHttpRequest' }.freeze
  SVG = '<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><rect width="10" height="10"/></svg>'.freeze

  def point_path(model_name, id)
    "/points/#{model_name}/#{TokenEncryptor.encrypt("map:#{model_name}:#{id}")}"
  end

  # Health and errors

  test "the health check answers 200 and isn't counted as a page view" do
    covers_route 'GET /health'
    get '/health'
    assert_equal 200, last_response.status
    assert_equal 0, PageView.count
  end

  test 'a page view keeps its query and referrer, less the values of tokens, keys and codes' do
    get '/events', { q: 'yoga', feedback_token: 'secret-token', api_key: 'secret-key', page: '2' },
        'HTTP_REFERER' => 'https://example.org/e/x?sign_in_code=123456&ref=mail'

    assert_equal 1, PageView.count
    page_view = PageView.first
    assert_equal '/events', page_view.path
    assert_equal 'q=yoga&feedback_token=[Filtered]&api_key=[Filtered]&page=2', page_view.query_string
    assert_equal 'https://example.org/e/x?sign_in_code=[Filtered]&ref=mail', page_view.referrer
  end

  test 'the error and not found pages render, and a path no route matches is a 404 with the not found page' do
    covers_route 'GET /error', 'GET /not_found'
    get '/error'
    assert_equal 200, last_response.status
    assert_includes last_response.body, 'Uhoh! Something went wrong.'

    get '/not_found'
    assert_equal 200, last_response.status
    assert_includes CGI.unescapeHTML(last_response.body), "Hmm, we couldn't find that page."

    get '/no-such-page'
    assert_equal 404, last_response.status
    assert_includes CGI.unescapeHTML(last_response.body), "Hmm, we couldn't find that page."
  end

  test "a page's error is the error page, with a 500" do
    # As in production, where the error handler renders the page rather than raising
    Dandelion::App.set(:raise_errors, false)
    begin
      Gathering.stub(:find_by_slug_or_id, proc { raise 'boom' }) { get '/g/any-gathering' }
    ensure
      Dandelion::App.set(:raise_errors, true)
    end

    assert_equal 500, last_response.status
    assert_equal 'text/html', last_response.media_type
    assert_includes last_response.body, 'Uhoh! Something went wrong.'
  end

  # MCP

  test 'MCP is stateless: GET opens no stream and DELETE ends no session, and both refuse a bad key' do
    covers_route 'GET /mcp', 'DELETE /mcp'
    header 'Accept', 'text/event-stream'
    get '/mcp'
    assert_equal 405, last_response.status
    assert_equal 'Method not allowed', JSON.parse(last_response.body).dig('error', 'message')

    delete '/mcp'
    assert_equal 200, last_response.status
    assert_equal({ 'success' => true }, JSON.parse(last_response.body))

    header 'Authorization', 'Bearer not-a-real-key'
    get '/mcp'
    assert_equal 401, last_response.status
    delete '/mcp'
    assert_equal 401, last_response.status
    assert_equal 'invalid_token', JSON.parse(last_response.body)['error']
  end

  # Icons and JSON

  test 'calendar icons draw a month and day, refusing anything else' do
    covers_route 'GET /icons/calendar/:month/:day'
    get '/icons/calendar/jan/5'
    assert_equal 200, last_response.status
    assert_equal 'image/svg+xml', last_response.media_type
    assert_includes last_response.body, '>JAN<'
    assert_includes last_response.body, '>5<'

    ['/icons/calendar/janu/5', '/icons/calendar/jan/123', '/icons/calendar/j%3Cn/5'].each do |path|
      get path
      assert_equal 400, last_response.status, path
    end
  end

  test 'image icons are only the SVGs in the icons folder' do
    covers_route 'GET /icons/image/:image'
    get '/icons/image/link'
    assert_equal 200, last_response.status
    assert_equal 'image/svg+xml', last_response.media_type
    assert_includes last_response.body, '<svg'

    ['/icons/image/no-such-icon', '/icons/image/..%2F..%2Fapp', '/icons/image/LINK'].each do |path|
      get path
      assert_equal 404, last_response.status, path
    end
  end

  test 'the wheel of the year lists the festivals and when they fall in each hemisphere' do
    covers_route 'GET /wheel-of-the-year.json'
    get '/wheel-of-the-year.json'
    assert_equal 200, last_response.status
    wheel = JSON.parse(last_response.body)
    assert_equal(ALMANAC_FESTIVALS.map { |festival| festival[:id].to_s }, wheel['festivals'].map { |festival| festival['id'] })
    assert_equal %w[north south], wheel['timeline'].keys
    wheel['timeline'].each_value do |timeline|
      assert timeline.any?
      assert(timeline.all? { |entry| Time.iso8601(entry['at']) && wheel['festivals'].any? { |festival| festival['id'] == entry['id'] } })
    end
  end

  test 'the wheel of the year\'s old address, from when it was a static file, takes you to the page' do
    covers_route 'GET /wheel-of-the-year.html'
    get '/wheel-of-the-year.html'
    assert_equal 301, last_response.status
    assert_equal '/wheel-of-the-year', URI(last_response.location).path
  end

  # QR codes

  test 'a QR code is a PNG or a PDF of the url given, and a 400 without one' do
    covers_route 'GET /qr'
    get '/qr.png', url: 'https://example.com/e/an-event'
    assert_equal 200, last_response.status
    assert_equal 'image/png', last_response.content_type
    assert last_response.body.start_with?("\x89PNG".b)
    # The PNG's width and height, from its header, are the 500 pixels asked for
    assert_equal [500, 500], last_response.body.byteslice(16, 8).unpack('NN')

    get '/qr.pdf', url: 'https://example.com/e/an-event'
    assert_equal 200, last_response.status
    assert_equal 'application/pdf', last_response.content_type
    assert last_response.body.start_with?('%PDF')

    get '/qr.png'
    assert_equal 400, last_response.status
  end

  # Books and films

  def with_library
    LIBRARY_CACHE[:books] = [{ slug: 'the-dawn-of-everything', title: 'The Dawn of Everything', book_id: '56269264', cover_image: '/images/books/56269264.jpg' }]
    LIBRARY_CACHE[:films] = [{ slug: 'koyaanisqatsi', name: 'Koyaanisqatsi', image: '/images/films/koyaanisqatsi.jpg' }]
    yield
  ensure
    LIBRARY_CACHE.delete(:books)
    LIBRARY_CACHE.delete(:films)
  end

  test "a book's page is its Goodreads page and its image its cover, and an unknown book is a 404" do
    covers_route 'GET /books/:slug'
    with_library do
      get '/books/the-dawn-of-everything'
      assert_equal 302, last_response.status
      assert_equal 'https://goodreads.com/book/show/56269264', last_response.location

      get '/books/the-dawn-of-everything.jpg'
      assert_equal 302, last_response.status
      assert_equal 'https://cdn.jsdelivr.net/gh/stephenreid321/stephenreid@master/site/images/books/56269264.jpg', last_response.location

      get '/books/no-such-book'
      assert_equal 404, last_response.status
    end
  end

  test "a film's image is its still, and an unknown film is a 404" do
    covers_route 'GET /films/:slug'
    with_library do
      get '/films/koyaanisqatsi.jpg'
      assert_equal 302, last_response.status
      assert_equal 'https://cdn.jsdelivr.net/gh/stephenreid321/stephenreid@master/site/images/films/koyaanisqatsi.jpg', last_response.location

      get '/films/no-such-film.jpg'
      assert_equal 404, last_response.status
    end
  end

  # Maps

  test "the homepage's map starts straight away, showing events, and the map trigger answers 200" do
    covers_route 'GET /map/home', 'GET /map/trigger'
    get '/map/home'
    assert_equal 200, last_response.status
    assert_includes last_response.body, 'url: "/events"'
    assert_includes last_response.body, 'fillScreen: true'
    refute_includes last_response.body, 'Click to view map'

    get '/map/trigger'
    assert_equal 200, last_response.status
  end

  test "a map point's popup shows an event, and a person only if their location is public" do
    covers_route 'GET /points/:model/:id'
    create_event(name: 'Map Meetup')
    get point_path('Event', @event.id)
    assert_equal 200, last_response.status
    assert_includes last_response.body, 'Map Meetup'

    shown = FactoryBot.create(:account, name: 'Pia Public', location_privacy: 'Public', has_signed_in: true)
    get point_path('Account', shown.id)
    assert_equal 200, last_response.status
    assert_includes last_response.body, 'Pia Public'

    unshown = FactoryBot.create(:account, name: 'Fay Followed', location_privacy: 'People I follow', has_signed_in: true)
    get point_path('Account', unshown.id)
    assert_equal 403, last_response.status
    get point_path('Organisationship', FactoryBot.create(:organisationship, account: unshown).id)
    assert_equal 403, last_response.status

    sign_in_with_rack(FactoryBot.create(:account, admin: true))
    get point_path('Account', unshown.id)
    assert_equal 200, last_response.status
    assert_includes last_response.body, 'Fay Followed'
  end

  test "a map point's id must be one a map gave out, for the model it names, of a model maps show" do
    covers_route 'GET /points/:model/:id'
    create_event
    token = TokenEncryptor.encrypt("map:Event:#{@event.id}")
    ["/points/Event/#{@event.id}", "/points/Organisation/#{token}", "/points/Event/#{token}x", point_path('Ticket', BSON::ObjectId.new)].each do |path|
      get path
      assert_equal 400, last_response.status, path
    end
  end

  test "a map point's popup doesn't show a private profile, even with its location public" do
    covers_route 'GET /points/:model/:id'
    hidden = FactoryBot.create(:account, name: 'Hana Hidden', location_privacy: 'Public', has_signed_in: true, hidden: true)
    get point_path('Account', hidden.id)
    assert_equal 403, last_response.status
    get point_path('Organisationship', FactoryBot.create(:organisationship, account: hidden).id)
    assert_equal 403, last_response.status

    sign_in_with_rack(hidden)
    get point_path('Account', hidden.id)
    assert_equal 200, last_response.status
    assert_includes last_response.body, 'Hana Hidden'
  end

  test "a map point's popup is a 404 once its record is gone" do
    covers_route 'GET /points/:model/:id'
    get point_path('Event', BSON::ObjectId.new)
    assert_equal 404, last_response.status
    get point_path('Account', BSON::ObjectId.new)
    assert_equal 404, last_response.status
  end

  # Uploads

  test 'someone signed in uploads an image for the editor, stored as a JPEG of theirs' do
    covers_route 'POST /upload'
    account = FactoryBot.create(:account)
    sign_in_with_rack(account)
    post '/upload', { upload: uploaded_file(File.binread('app/assets/images/coop.png'), 'coop.png', 'image/png') }, XHR
    assert_equal 200, last_response.status
    url = JSON.parse(last_response.body)['default']
    upload = Upload.last
    assert_equal account.id, upload.account_id
    assert_equal 'jpeg', upload.file.format
    assert_equal upload.file.url, url
  end

  test "uploads refuse files that aren't images, before libvips sees them, and anyone signed out" do
    covers_route 'POST /upload'
    sign_in_with_rack(FactoryBot.create(:account))
    [[SVG, 'drawing.svg', 'image/svg+xml'], [SVG, 'drawing.jpg', 'image/jpeg'], ['hello', 'notes.txt', 'text/plain']].each do |data, filename, type|
      without_libvips { post '/upload', { upload: uploaded_file(data, filename, type) }, XHR }
      assert_equal 422, last_response.status, filename
      assert_equal 'Only images can be uploaded', JSON.parse(last_response.body).dig('error', 'message')
    end
    assert_equal 0, Upload.count

    clear_cookies
    post '/upload', { upload: uploaded_file(File.binread('app/assets/images/coop.png'), 'coop.png', 'image/png') }, XHR
    assert_equal 403, last_response.status
    assert_equal 0, Upload.count
  end

  # YouTube thumbnails

  # YouTube's thumbnails: the app's test image for the sizes served, and a 404 for others. Gives the URLs asked for
  def stub_youtube(served, body: File.binread('app/assets/images/test-event.jpg'), &)
    requested = []
    response = Struct.new(:status, :body) do
      def success? = status == 200
    end
    fetch = lambda do |url, *|
      requested << url
      served.any? { |size| url.end_with?("/#{size}.jpg") } ? response.new(200, body) : response.new(404, 'Not Found')
    end
    Faraday.stub(:get, fetch, &)
    requested
  end

  # Within a few levels, as JPEG moves them
  def assert_colour(expected, actual, message = nil)
    assert expected.zip(actual).all? { |e, a| (e - a).abs <= 12 }, "#{message}: expected #{expected.inspect}, got #{actual.inspect}"
  end

  test "YouTube thumbnails are the video's thumbnail, cropped to 16:9 with a play button, falling back to the smaller one" do
    covers_route 'GET /youtube_thumb/:id'
    # A 640x480 thumbnail, as YouTube's sddefault is, red across its top 60 rows and grey below
    frame = (Vips::Image.black(640, 480, bands: 3) + 120).draw_rect([200, 40, 40], 0, 0, 640, 60, fill: true)
    requested = stub_youtube(%w[sddefault hqdefault], body: frame.cast(:uchar).write_to_buffer('.jpg', Q: 95)) do
      get '/youtube_thumb/dQw4w9WgXcQ'
    end
    assert_equal 200, last_response.status
    assert_equal 'image/jpeg', last_response.media_type
    assert_equal ['https://i.ytimg.com/vi/dQw4w9WgXcQ/sddefault.jpg'], requested

    thumbnail = Vips::Image.new_from_buffer(last_response.body, '')
    assert_equal [640, 360, 3], [thumbnail.width, thumbnail.height, thumbnail.bands]
    play = Vips::Image.new_from_file('app/assets/images/youtube.png')
    # The video's thumbnail from 60px down, and the play button in the middle
    assert_colour [120, 120, 120], thumbnail.getpoint(10, 10), 'corner'
    assert_colour play.getpoint(play.width / 2, play.height / 2).first(3), thumbnail.getpoint(320, 180), 'middle'
    assert_colour play.getpoint(play.width / 4, play.height / 2).first(3),
                  thumbnail.getpoint(((640 - play.width) / 2) + (play.width / 4), 180), 'button'

    requested = stub_youtube(%w[hqdefault]) { get '/youtube_thumb/dQw4w9WgXcQ' }
    assert_equal 200, last_response.status
    assert_equal %w[sddefault hqdefault].map { |size| "https://i.ytimg.com/vi/dQw4w9WgXcQ/#{size}.jpg" }, requested

    stub_youtube([]) { get '/youtube_thumb/dQw4w9WgXcQ' }
    assert_equal 404, last_response.status

    # Nor anything but a JPEG
    [File.binread('app/assets/images/coop.png'), 'not an image'].each do |body|
      stub_youtube(%w[sddefault], body:) { get '/youtube_thumb/dQw4w9WgXcQ' }
      assert_equal 404, last_response.status
    end
  end

  test "YouTube thumbnails refuse anything that isn't a video id, fetching nothing" do
    covers_route 'GET /youtube_thumb/:id'
    ['/youtube_thumb/short', '/youtube_thumb/dQw4w9WgXcQ1', '/youtube_thumb/dQw4w9W.XcQ'].each do |path|
      requested = stub_youtube(%w[sddefault]) { get path }
      assert_equal 400, last_response.status, path
      assert_empty requested
    end
  end

  # The Stripe row splitter

  test 'the Stripe row splitter takes a CSV from someone signed in, and gives back its rows split by ticket type' do
    covers_route 'GET /stripe_row_splitter', 'POST /stripe_row_splitter'
    sign_in_with_rack(FactoryBot.create(:account))
    get '/stripe_row_splitter'
    assert_equal 200, last_response.status
    assert_includes last_response.body, 'name="csv"'

    description = 'Bach Cantatas, Tue 3 Feb 2026, 19:00 at St Mary, London: Standard £10x2, Concession £5x1'
    csv = CSV.generate { |rows| rows << %w[id Description Amount Currency] << ['ch_1', description, '25.00', 'gbp'] }
    post '/stripe_row_splitter', csv: uploaded_file(csv, 'payments.csv', 'text/csv')
    assert_equal 200, last_response.status
    assert_equal 'text/csv', last_response.media_type
    assert_equal [%w[id Description Amount Currency],
                  ['ch_1', 'Bach Cantatas, Tue 3 Feb 2026, 19:00 at St Mary, London: Standard £10x2', '20.00', 'gbp'],
                  ['ch_1', 'Bach Cantatas, Tue 3 Feb 2026, 19:00 at St Mary, London: Concession £5x1', '5.00', 'gbp']], CSV.parse(last_response.body)

    post '/stripe_row_splitter', csv: 'not a file'
    assert_equal 400, last_response.status
  end

  def stripe_row_splitter_csv
    description = 'Bach Cantatas, Tue 3 Feb 2026, 19:00 at St Mary, London: Standard £10x2, Concession £5x1'
    CSV.generate { |rows| rows << %w[id Description Amount Currency] << ['ch_1', description, '25.00', 'gbp'] }
  end

  test 'the Stripe row splitter needs someone signed in' do
    covers_route 'GET /stripe_row_splitter', 'POST /stripe_row_splitter'
    get '/stripe_row_splitter'
    assert_equal 302, last_response.status
    assert_equal '/accounts/new', URI(last_response.location).path

    post '/stripe_row_splitter', csv: uploaded_file(stripe_row_splitter_csv, 'payments.csv', 'text/csv')
    assert_equal 302, last_response.status
    assert_equal '/accounts/new', URI(last_response.location).path
    refute_includes last_response.body, 'Concession £5x1'
  end

  test 'the Stripe row splitter refuses a CSV over 5 MB' do
    covers_route 'POST /stripe_row_splitter'
    sign_in_with_rack(FactoryBot.create(:account))
    filler = CSV.generate_line(['ch_2', 'x' * 1000, '1.00', 'gbp'])
    csv = stripe_row_splitter_csv + (filler * ((StripeRowSplitter::MAX_UPLOAD_SIZE / filler.bytesize) + 1))
    post '/stripe_row_splitter', csv: uploaded_file(csv, 'payments.csv', 'text/csv')
    assert_equal 413, last_response.status

    post '/stripe_row_splitter', csv: uploaded_file(stripe_row_splitter_csv, 'payments.csv', 'text/csv')
    assert_equal 200, last_response.status
  end

  test 'the Stripe row splitter takes a few CSVs at a time from everyone at once, and emails the admins when that is reached' do
    covers_route 'POST /stripe_row_splitter'
    admin = FactoryBot.create(:account, admin: true)
    limit = SiteLimit::LIMITS[:stripe_row_splitter][:limit]
    # Counted every 10 minutes, so from the start of an hour, which starts one
    travel_to(Time.zone.at(((Time.now.to_i / 1.hour) * 1.hour) + 1.minute))
    emails = recorded_emails do
      # From two accounts and many IPs, it's the same count
      sign_in_with_rack(FactoryBot.create(:account))
      limit.times do |i|
        sign_in_with_rack(FactoryBot.create(:account)) if i == limit / 2
        post '/stripe_row_splitter', { csv: uploaded_file(stripe_row_splitter_csv, 'payments.csv', 'text/csv') }, 'REMOTE_ADDR' => "10.0.0.#{i + 1}"
        assert_equal 200, last_response.status
      end
      sign_in_with_rack(FactoryBot.create(:account))
      2.times do
        post '/stripe_row_splitter', csv: uploaded_file(stripe_row_splitter_csv, 'payments.csv', 'text/csv')
        assert_equal 429, last_response.status
      end

      travel 10.minutes
      post '/stripe_row_splitter', csv: uploaded_file(stripe_row_splitter_csv, 'payments.csv', 'text/csv')
      assert_equal 200, last_response.status
    end
    # Once, as it's first reached (signing in emails the accounts that sign in)
    alerts = emails.select { |email| email.recipients.include?(admin.email) }
    assert_equal 1, alerts.length
    assert_includes alerts[0].subject_line, 'stripe_row_splitter reached its limit'
    assert_includes alerts[0].text, "#{limit} Stripe CSVs were split within 10 minutes"
  end

  # Feedback, questions and referrals

  test 'feedback and questions need someone signed in, and something to send' do
    covers_route 'POST /feedback', 'POST /docs/question'
    account = FactoryBot.create(:account)
    emails = with_env('FOUNDER_EMAIL' => 'founder@example.com') do
      recorded_emails do
        post '/feedback', feedback: 'Hello'
        assert_equal 302, last_response.status
        post '/docs/question', question: 'Hello?'
        assert_equal 302, last_response.status

        sign_in_with_rack(account)
        post '/feedback'
        assert_equal 400, last_response.status
        post '/docs/question'
        assert_equal 400, last_response.status
      end
    end
    # Only signing in's own email
    assert_empty(emails.select { |email| email.recipients.include?('founder@example.com') })
  end

  # OpenRouter's transcription, faked: answers with what answer returns (or raises it), and records what it was sent
  def stub_transcription(answer = ->(_bytes) { 'I love the new checkout' }, &)
    calls = []
    transcribe = lambda do |audio, format:, **|
      audio.rewind
      bytes = audio.read
      calls << { bytes: bytes, format: format }
      answer.call(bytes)
    end
    OpenRouter.stub(:transcribe, transcribe, &)
    calls
  end

  test 'a voice note is transcribed for someone signed in, in the format their browser recorded it' do
    covers_route 'POST /feedback/transcription'
    calls = stub_transcription do
      post '/feedback/transcription', audio: uploaded_file('webm audio', 'voice-note.webm', 'audio/webm')
      assert_equal 302, last_response.status

      sign_in_with_rack(FactoryBot.create(:account))
      post '/feedback/transcription', audio: uploaded_file('webm audio', 'voice-note.webm', 'audio/webm')
      assert_equal 200, last_response.status
      assert_equal({ 'text' => 'I love the new checkout' }, JSON.parse(last_response.body))

      post '/feedback/transcription', audio: uploaded_file('mp4 audio', 'voice-note.m4a', 'audio/mp4')
      assert_equal 200, last_response.status
    end
    assert_equal [{ bytes: 'webm audio', format: 'webm' }, { bytes: 'mp4 audio', format: 'm4a' }], calls
  end

  test "a voice note isn't transcribed without audio, in a format we can't send, or too long" do
    covers_route 'POST /feedback/transcription'
    sign_in_with_rack(FactoryBot.create(:account))
    calls = stub_transcription do
      post '/feedback/transcription'
      assert_equal 400, last_response.status
      post '/feedback/transcription', audio: 'not a file'
      assert_equal 400, last_response.status
      post '/feedback/transcription', audio: uploaded_file('<svg/>', 'voice-note.svg', 'image/svg+xml')
      assert_equal 415, last_response.status
      post '/feedback/transcription', audio: uploaded_file('a' * (25.megabytes + 1), 'voice-note.webm', 'audio/webm')
      assert_equal 413, last_response.status
    end
    assert_empty calls
  end

  test "a voice note that's silent or can't be transcribed says so" do
    covers_route 'POST /feedback/transcription'
    sign_in_with_rack(FactoryBot.create(:account))
    stub_transcription(->(_bytes) { ' ' }) do
      post '/feedback/transcription', audio: uploaded_file('silence', 'voice-note.webm', 'audio/webm')
    end
    assert_equal 422, last_response.status
    stub_transcription(->(_bytes) { raise Faraday::TimeoutError }) do
      post '/feedback/transcription', audio: uploaded_file('audio', 'voice-note.webm', 'audio/webm')
    end
    assert_equal 502, last_response.status
  end

  test 'a few voice notes are transcribed an hour from everyone at once, and the admins are emailed when that is reached' do
    covers_route 'POST /feedback/transcription'
    admin = FactoryBot.create(:account, admin: true)
    limit = SiteLimit::LIMITS[:voice_note][:limit]
    travel_to(Time.zone.at(((Time.now.to_i / 1.hour) * 1.hour) + 1.minute))
    emails = nil
    calls = stub_transcription do
      emails = recorded_emails do
        # From two accounts and many IPs, it's the same count
        sign_in_with_rack(FactoryBot.create(:account))
        limit.times do |i|
          sign_in_with_rack(FactoryBot.create(:account)) if i == limit / 2
          post '/feedback/transcription', { audio: uploaded_file('audio', 'voice-note.webm', 'audio/webm') }, 'REMOTE_ADDR' => "10.0.0.#{i + 1}"
          assert_equal 200, last_response.status
        end
        sign_in_with_rack(FactoryBot.create(:account))
        2.times do
          post '/feedback/transcription', audio: uploaded_file('audio', 'voice-note.webm', 'audio/webm')
          assert_equal 429, last_response.status
        end

        travel 1.hour
        post '/feedback/transcription', audio: uploaded_file('audio', 'voice-note.webm', 'audio/webm')
        assert_equal 200, last_response.status
      end
    end
    assert_equal limit + 1, calls.length
    alerts = emails.select { |email| email.recipients.include?(admin.email) }
    assert_equal 1, alerts.length
    assert_includes alerts[0].subject_line, 'voice_note reached its limit'
    assert_includes alerts[0].text, "#{limit} voice notes were transcribed within 1 hour"
  end

  test "a referral reward can't be claimed by someone else, for too little, or twice" do
    covers_route 'POST /referrals/:id/claim'
    admin = FactoryBot.create(:account, admin: true)
    referrer = FactoryBot.create(:account)
    create_organisation(referrer: referrer)
    contribution = @organisation.organisation_contributions.create!(amount: 50, currency: 'EUR', payment_completed: true)

    emails = recorded_emails do
      post "/referrals/#{@organisation.id}/claim"
      assert_equal 302, last_response.status

      sign_in_with_rack(@account)
      post "/referrals/#{@organisation.id}/claim"
      assert_equal 404, last_response.status

      sign_in_with_rack(referrer)
      post "/referrals/#{@organisation.id}/claim"
      assert_equal 400, last_response.status

      contribution.set(amount: 200)
      @organisation.set(reward_claimer_id: @account.id)
      post "/referrals/#{@organisation.id}/claim"
      assert_equal 400, last_response.status
    end
    # Only signing in's own emails
    assert_empty(emails.select { |email| email.recipients.include?(admin.email) })
    assert_equal @account.id, @organisation.reload.reward_claimer_id
  end

  test 'a new referral needs £100 given to Dandelion for its reward, while one made before then keeps €100' do
    covers_route 'POST /referrals/:id/claim'
    referrer = FactoryBot.create(:account)
    create_organisation(referrer: referrer)
    # €105 is over €100 but under £100 at the tests' fixed rates
    @organisation.organisation_contributions.create!(amount: 105, currency: 'EUR', payment_completed: true)
    assert @organisation.reload.referred_at

    sign_in_with_rack(referrer)
    post "/referrals/#{@organisation.id}/claim"
    assert_equal 400, last_response.status
    assert_nil @organisation.reload.reward_claimer_id

    @organisation.set(referred_at: nil)
    post "/referrals/#{@organisation.id}/claim"
    assert_equal 302, last_response.status
    assert_equal referrer.id, @organisation.reload.reward_claimer_id
  end

  # Messages, notifications and the network

  test "the notifications menu is the signed-in account's own, cached for a minute" do
    covers_route 'GET /notifications'
    account = FactoryBot.create(:account)
    other = FactoryBot.create(:account)
    Fragment.create!(key: "/notifications?account_id=#{other.id}", value: "other's notifications", expires: 1.hour.from_now)

    get '/notifications', {}, XHR
    assert_equal 403, last_response.status

    sign_in_with_rack(account)
    # It's a pagelet the nav loads, not a page
    get '/notifications'
    assert_equal '/', URI(last_response.location).path

    get '/notifications', { account_id: other.id }, XHR
    assert last_response.ok?
    assert_not_includes last_response.body, "other's notifications"
    fragment = Fragment.find_by(key: "/notifications?account_id=#{account.id}")
    assert_equal fragment.value, last_response.body
    assert_in_delta 1.minute.from_now, fragment.expires, 10
  end

  test 'checking messages and notifications marks only the signed-in account, and clears only its notifications' do
    covers_route 'POST /checked_messages', 'POST /checked_notifications'
    account = FactoryBot.create(:account)
    other = FactoryBot.create(:account)
    [account, other].each { |a| Fragment.create!(key: "/notifications?account_id=#{a.id}", value: 'cached', expires: 1.hour.from_now) }

    post '/checked_messages', {}, XHR
    assert_equal 403, last_response.status
    post '/checked_notifications', {}, XHR
    assert_equal 403, last_response.status

    sign_in_with_rack(account)
    post '/checked_messages', { account_id: other.id }, XHR
    assert_equal 200, last_response.status
    post '/checked_notifications', { account_id: other.id }, XHR
    assert_equal 200, last_response.status

    account.reload
    other.reload
    assert account.last_checked_messages
    assert account.last_checked_notifications
    assert_nil other.last_checked_messages
    assert_nil other.last_checked_notifications
    assert_nil Fragment.find_by(key: "/notifications?account_id=#{account.id}")
    assert Fragment.find_by(key: "/notifications?account_id=#{other.id}")
  end

  test 'mentioning someone searches only the people one follows and the other members of their gatherings' do
    covers_route 'GET /network'
    account = FactoryBot.create(:account)
    followed = FactoryBot.create(:account, name: 'Bea Followed')
    FactoryBot.create(:account, name: 'Bea Stranger')
    Follow.create!(follower: account, followee: followed)
    create_gathering(privacy: 'open')
    @gathering.memberships.create!(account: account)
    member = create_gathering_member(name: 'Bea Member')
    refute Follow.find_by(follower: account, followee: member)
    # Someone in a gathering the account isn't in
    FactoryBot.create(:gathering, account: FactoryBot.create(:account, name: 'Bea Elsewhere'))

    get '/network', { q: 'Bea' }, XHR
    assert_equal 403, last_response.status

    sign_in_with_rack(account)
    get '/network', { q: 'Bea' }, XHR
    assert_equal 200, last_response.status
    assert_equal({ 'Bea Followed' => followed.username, 'Bea Member' => member.username }, JSON.parse(last_response.body).to_h { |person| person.values_at('key', 'value') })
  end
end
