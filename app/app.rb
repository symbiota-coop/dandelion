module Dandelion
  class App < Padrino::Application
    register Padrino::Rendering
    register Padrino::Helpers
    register WillPaginate::Sinatra

    use Sentry::Rack::CaptureExceptions

    # Via :sessions (not `use`) so the session sits inside Rack::Protection and its origin checks can drop it
    set :sessions, expire_after: 1.year.to_i, same_site: :lax, secure: Padrino.env == :production
    use SessionCookieWrites
    use Rack::CrawlerDetect
    use Rack::Attack
    use ListingConcurrencyLimit
    use Dragonfly::Middleware
    use OmniAuth::Builder do
      provider :account
      provider :google_oauth2, ENV['GOOGLE_CLIENT_ID'], ENV['GOOGLE_CLIENT_SECRET'], { image_size: 400 }
      provider :ethereum
      provider :atproto
    end
    use Rack::Cors do
      allow do
        origins '*'
        resource '*', headers: :any, methods: [:get]
      end
      allow do
        origins '*'
        resource '/mcp', headers: :any, methods: [:get, :post, :delete]
      end
    end
    OmniAuth.config.on_failure = proc { |env|
      OmniAuth::FailureEndpoint.new(env).redirect_to_failure
    }

    set :public_folder, Padrino.root('app', 'assets')

    # Versioned asset URLs (cachebust's ?digest) never change, so browsers and Cloudflare may keep them for a year.
    # Only when the digest is this file's: mid-deploy, a page from the new instance can ask the old one for
    # app.js?<new digest>, and the old file must not be kept under the new URL. Nor is a 404 ever kept
    def static!(options = {})
      if !request.query_string.empty? && static_file?(request.path_info)
        if request.query_string == asset_digest(request.path_info)
          cache_control :public, :immutable, max_age: 1.year.to_i
        else
          cache_control :no_store
        end
      end
      super
    end
    set :default_builder, 'BootstrapFormBuilder'
    # Rack::Protection drops the session of an unsafe request whose Origin or Referer it doesn't trust, so the route
    # runs signed out. Browsers send Origin: null on a form POST from a page with Referrer-Policy: no-referrer (our
    # order pages), so people were signed out by our own forms and POST links. A request the browser itself marks
    # Sec-Fetch-Site: same-origin came from our own pages, whatever its Origin says, and no page can set that header
    set :protection, except: :frame_options, allow_if: ->(env) { env['HTTP_SEC_FETCH_SITE'] == 'same-origin' }
    # No CSRF tokens: the SameSite=Lax session cookie and Rack::Protection's origin checks above are our CSRF
    # defence, so forms, data-method links and scripts' POSTs carry no token. Set explicitly, as Padrino warns
    # (and from 1.0 turns tokens on) when sessions are on and this is left at its default
    disable :protect_from_csrf

    before do
      # Each request starts in English: the thread may have served another viewer's language
      I18n.locale = I18n.default_locale
      # Health checks hit the instance directly, so they must skip the BASE_URI redirect (and page views)
      next if ['/mcp', '/health'].include?(request.path)

      redirect "#{ENV['BASE_URI']}#{request.fullpath}" if ENV['REDIRECT_BASE'] && ENV['BASE_URI'] && (ENV['BASE_URI'] != "#{request.scheme}://#{request.env['HTTP_HOST']}")
      set_time_zone
      fix_params!
      Sentry.set_tags(xhr: request.xhr? ? 'true' : 'false')
      # XHR responses are pagelets and partials that must be fresh, and often share a URL with the full page,
      # so the browser mustn't store them (a stored partial could be shown in place of the page on back navigation)
      cache_control :no_store if request.xhr?
      # ...and the other way round, a stored full page mustn't answer a pagelet's request for the same URL (the page
      # loaded into its own newsfeed on back navigation), so the browser keys its cache by whether a request is XHR
      response['Vary'] = 'X-Requested-With, Accept-Language'
      if link_token_param
        sign_in_via_link_token
      elsif params[:sign_in_code]
        sign_in_via_code
      elsif params[:api_key] && request.path.match?(%r{\A/z(/|\.|\z)})
        sign_in_via_api_key
      end
      set_locale
      PageView.create(request: request) if !request.head? && File.extname(request.path).blank? && !request.xhr? && !request.is_crawler? && !request.path.match?(%r{\A/z(/|\.|\z)})
      @adjectives = t('controllers.app.adjectives')
      @og_desc = t('controllers.app.og_desc', adjectives: @adjectives.join(' · '))
      @og_image = "#{ENV['BASE_URI']}/images/link.png"
      if current_account
        # Pagelets and polls are XHR, so skipping them saves a write on most requests; page loads keep it current
        current_account.set(last_active: Time.now) unless request.xhr?
        Sentry.set_user(id: current_account.id.to_s, email: current_account.email)
      end
    end

    after do
      unless @embeddable
        response['X-Frame-Options'] = 'SAMEORIGIN'
        response['Content-Security-Policy'] ||= "frame-ancestors 'self'"
      end

      route = request.route_obj
      next unless route

      route_path = route.original_path.to_s.sub(/\(\.:format\)\?\z/, '')
      # Padrino gives the root route an empty path
      route_path = '/' if route_path.empty?
      name = "#{request.request_method} #{route_path}"

      # The format the route parsed (/e/:slug.ics), not the path's extension, which can be part of a param
      # (/u/nika.shoot is GET /u/:username)
      ext = ".#{params[:format]}" if params[:format]
      name = "#{name}#{ext}" if ext && !name.end_with?(ext)

      scope = Sentry.get_current_scope
      scope&.set_transaction_name(name, source: :route)
      scope&.get_transaction&.set_name(name, source: :route)
    end

    error do
      # A JSON route's error is JSON, like its refusals ({ error: }), for the script that asked: rendering the page in
      # the route's JSON content type makes Padrino look for a JSON layout, and raise again
      next { error: 'Something went wrong' }.to_json if content_type == :json

      content_type 'text/html'
      erb :error, layout: :application
    end

    get '/error' do
      erb :error, layout: :application
    end

    not_found do
      # A route that rendered its own 404 page (/daily's missing dates) keeps it
      next if @own_not_found_page

      content_type 'text/html'
      erb :not_found, layout: :application
    end

    get '/not_found' do
      erb :not_found, layout: :application
    end

    head '/' do
      200
    end

    # Render's health check: only route traffic to an instance once it's serving
    get '/health' do
      200
    end

    get '/' do
      if current_account
        # signed in
        if request.xhr?
          notifications = current_account.network_notifications.includes(:circle, :notifiable).order('created_at desc').paginate(page: params[:page])
          partial :newsfeed, locals: { notifications: notifications, include_circle_name: true }
        else
          @body_class = 'canvas'
          erb :home_signed_in
        end
      elsif request.xhr?
        # not signed in
        400
      else
        @from = Time.zone.today
        @events_search_order = 'trending'
        @no_content_padding_bottom = true
        @accounts = []
        erb :home_not_signed_in
      end
    end

    post '/sidebar' do
      session[:sidebar_minified] = params[:minified] == 'true' ? 'minified' : 'unminified'
      { sidebar_minified: session[:sidebar_minified] }.to_json
    end

    get '/notifications' do
      sign_in_required!
      if request.xhr?
        cp(:notifications, key: "/notifications?account_id=#{current_account.id}", expires: 1.minute.from_now)
      else
        redirect '/'
      end
    end

    post '/checked_notifications' do
      sign_in_required!
      Fragment.in_every_locale("/notifications?account_id=#{current_account.id}").destroy_all
      current_account.set(last_checked_notifications: Time.now)
      200
    end

    post '/checked_messages' do
      sign_in_required!
      current_account.set(last_checked_messages: Time.now)
      200
    end

    get '/feedback' do
      @sent = true
      partial :feedback
    end

    post '/feedback' do
      sign_in_required!
      halt 400 unless params[:feedback]

      EmailHelper.send_to_founder(
        subject: "[Feedback] #{current_account.name}",
        body_text: [
          params[:feedback],
          '',
          "Account: #{ENV['BASE_URI']}/u/#{current_account.username}",
          "Email: #{current_account.email}"
        ].join("\n"),
        reply_to: current_account.email
      )

      200
    end

    # A voice note recorded in the feedback box (voice_note.js), transcribed for the person to check and send as their
    # feedback
    post '/feedback/transcription', provides: :json do
      sign_in_required!
      audio = params[:audio]
      halt 400 unless audio.is_a?(Tempfile)
      halt 413 if audio.size > OpenRouter::TRANSCRIPTION_MAX_BYTES
      format = File.extname(audio.original_filename.to_s).delete_prefix('.').downcase
      halt 415 unless OpenRouter::TRANSCRIPTION_FORMATS.include?(format)
      # Each costs an OpenRouter request
      halt 429 unless AccountLimit.allow?(:voice_note, current_account)

      text = begin
        OpenRouter.transcribe(audio, format: format, timeout: 60)
      rescue Faraday::Error
        halt 502
      end
      halt 422 if text.blank?

      { text: text.strip }.to_json
    end

    get '/network', provides: :json do
      sign_in_required!
      if (@q = params[:q])
        @accounts = current_account.network
        @accounts = @accounts.and(:id.in => Account.search(@q, @accounts).pluck(:id))
        @accounts.map do |account|
          { key: account.name, value: account.username, image: account.image_thumb_or_gravatar_url, avatar_class: account.avatar_class }
        end.to_json
      end
    end

    get '/birthdays', provides: [:html, :ics] do
      sign_in_via_ics_key if content_type == :ics
      sign_in_required!
      case content_type
      when :html
        @account_ids = current_account.following.ids_by_next_birthday(current_account)
        @account_ids = @account_ids.paginate(page: params[:page], per_page: 20)
        erb :birthdays
      when :ics
        cal = Icalendar::Calendar.new
        cal.append_custom_property('X-WR-CALNAME', 'Birthdays')
        # As the page does: not private profiles (Account.ids_by_next_birthday), nor birthdays hidden from this account
        current_account.following.and(hidden: false).each do |account|
          next unless viewable?(account, :date_of_birth)
          # nil for a February 29 birthday in a year without one, as on the birthdays page
          next unless (next_birthday = account.next_birthday)

          cal.event do |e|
            e.summary = "#{account.name}'s #{(account.age + 1).ordinalize} birthday"
            e.dtstart = Icalendar::Values::Date.new(next_birthday.to_date)
            e.description = %(#{ENV['BASE_URI']}/u/#{account.username})
            e.uid = account.id.to_s
          end
        end
        cal.to_ical
      end
    end

    post '/upload' do
      sign_in_required!
      upload = current_account.uploads.new(file: params[:upload])
      # image? reads the header with libvips, so only on the bytes of an image it may read (ImageSignature)
      halt 422, { error: { message: t('controllers.app.upload_images_only') } }.to_json unless upload.file && ImageSignature.allowed?(upload.file) && upload.file.image?
      upload.save
      halt 422, { error: { message: t('controllers.app.upload_failed') } }.to_json unless upload.persisted?
      { default: upload.file.url }.to_json
    end

    get '/referrals' do
      sign_in_required!
      @organisations = current_account.organisations_as_referrer
      erb :referrals
    end

    post '/referrals/:id/claim' do
      sign_in_required!
      @organisation = current_account.organisations_as_referrer.find(params[:id]) || not_found
      revenue = @organisation.referral_revenue

      halt 400 if revenue < @organisation.referral_reward_threshold || @organisation.reward_claimer_id.present?

      Mailer.deliver(
        to: Account.and(admin: true),
        subject: "[Reward claim] #{current_account.name} for #{@organisation.name}",
        text: [
          "Reward claimer: #{ENV['BASE_URI']}/u/#{current_account.username}",
          "Referrer: #{@organisation.referrer ? "#{ENV['BASE_URI']}/u/#{@organisation.referrer.username}" : '—'}",
          "Organisation: #{ENV['BASE_URI']}/o/#{@organisation.slug}",
          "Total revenue: #{m(revenue, revenue.currency.iso_code)}"
        ].join("\n")
      )

      @organisation.set(reward_claimer_id: current_account.id)

      flash[:notice] = t('controllers.app.referral_claimed')
      redirect '/referrals'
    end

    get '/stripe_row_splitter' do
      sign_in_required!
      erb :stripe_row_splitter
    end

    post '/stripe_row_splitter', provides: :csv do
      sign_in_required!
      halt 400 unless params[:csv].is_a?(Tempfile)
      halt 413, t('controllers.app.csv_too_big') if params[:csv].size > StripeRowSplitter::MAX_UPLOAD_SIZE
      halt 429 unless AccountLimit.allow?(:stripe_row_splitter, current_account)
      StripeRowSplitter.split(File.read(params[:csv].path))
    end

    get '/donate' do
      erb :donate
    end

    get '/code' do
      erb :'code/code'
    end

    get '/privacy' do
      erb :privacy
    end

    get '/cookies' do
      erb :cookies
    end

    get '/terms' do
      erb :terms
    end

    # The sidebar's language switcher: the session keeps the choice, and a signed in account too, so their emails follow
    post '/locale' do
      halt 400 unless Translation.locale?(params[:locale])
      session[:locale] = params[:locale]
      current_account&.set(locale: params[:locale])
      return_to = params[:return_to].to_s
      redirect(return_to.start_with?('/') && !return_to.start_with?('//') && !return_to.include?('\\') ? return_to : '/')
    end

    get '/contact' do
      erb :contact
    end

    get '/design' do
      @title = 'Design guide'
      @og_image = "#{ENV['BASE_URI']}/images/design.png"
      @og_desc = 'The visual language of Dandelion: colour, type, spacing and components, rendered from the live CSS'
      erb :design
    end

    get '/wheel-of-the-year' do
      erb :wheel_of_the_year, layout: false
    end

    # Where the page was when it was a static file
    get '/wheel-of-the-year.html' do
      redirect '/wheel-of-the-year', 301
    end

    get '/wheel-of-the-year.json', provides: :json do
      wheel_of_the_year.to_json
    end

    get '/features' do
      @no_content_padding_bottom = true
      @title = t('controllers.app.features_title')
      @og_image = "#{ENV['BASE_URI']}/images/features.png"
      erb :features
    end

    get '/dandelion-vs-luma' do
      @no_content_padding_bottom = true
      @title = t('controllers.app.luma_title')
      @og_image = "#{ENV['BASE_URI']}/images/dandelion_vs_luma.png"
      @og_desc = t('controllers.app.luma_og_desc')
      erb :dandelion_vs_luma
    end

    get '/search' do
      if request.xhr?
        @type = params[:type]
        @q = params[:term]
        halt if @q.nil? || @q.length < 3 || @q.length > 200
        model_class = @type ? search_type_to_model(@type) : nil
        perform_ajax_search(@q, model_class).to_json
      else
        detected_type, @q = parse_search_query(params[:q])
        @type = detected_type || params[:type] || 'events'
        model_class = search_type_to_model(@type)
        perform_full_search(@q, model_class)
        erb :search
      end
    end

    # /search's precise search options for someone signed in: the words split among the listing's search fields
    # ('yoga in devon' as yoga, near devon) by SearchQuerySplitter, which costs an OpenRouter request for each new
    # search, hence the account and its limit. Where they can't be split, the listing searches all the words
    post '/search/precise' do
      sign_in_required!
      type = params[:type]
      q = params[:q]
      halt 400 unless SearchQuerySplitter::FIELDS.key?(type) && q.is_a?(String) && q.strip.present? && q.length <= 200

      today = Time.zone.today
      fields = SearchQuerySplitter.cached(q, type: type, today: today)
      fields ||= SearchQuerySplitter.split(q, type: type, today: today) if AccountLimit.allow?(:precise_search, current_account)
      redirect precise_search_url(type, fields || { 'q' => q })
    end

    # The same link opened in a new tab, which a browser asks for with a GET: all the words, as a GET doesn't ask the AI
    get '/search/precise' do
      halt 400 unless SearchQuerySplitter::FIELDS.key?(params[:type]) && params[:q].is_a?(String)

      redirect precise_search_url(params[:type], { 'q' => params[:q] })
    end

    %w[get post delete].each do |method|
      send(method, '/mcp') do
        status, headers, body = Dandelion::MCP.handle_http_request(request)
        [status, headers, body]
      end
    end

    get '/theme.css' do
      content_type 'text/css'
      theme_color = DEFAULT_THEME_COLOR
      if params[:theme_color]
        requested = params[:theme_color].start_with?('#') ? params[:theme_color] : "##{params[:theme_color]}"
        # Validate hex color format: # followed by 3 or 6 hexadecimal characters
        theme_color = clamp_color(requested) if requested.match?(/\A#[0-9A-Fa-f]{3}\z|\A#[0-9A-Fa-f]{6}\z/)
      end
      ":root {\n  #{theme_css_variables(theme_color)}\n}"
    end
  end
end
