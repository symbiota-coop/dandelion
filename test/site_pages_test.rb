require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")

# The site's own pages, as a person sees them: the policies, contact, features and comparison pages, the code and
# docs, the library, a location's page, recommendations, referral rewards, feedback and questions to us, and the sidebar
class SitePagesTest < ActiveSupport::TestCase
  include Capybara::DSL

  test 'the policy, contact, features and comparison pages are open to anyone' do
    covers_route 'GET /privacy', 'GET /cookies', 'GET /terms', 'GET /contact', 'GET /features', 'GET /dandelion-vs-luma'
    {
      '/privacy' => 'Privacy Policy',
      '/cookies' => 'Cookie Policy',
      '/terms' => 'Dandelion Terms and Conditions',
      '/contact' => 'Contact us',
      '/features' => 'Events & Ticketing',
      '/dandelion-vs-luma' => 'Why organisers are switching'
    }.each do |path, heading|
      visit path
      assert page.has_css?('h1, h2', text: heading), "#{path} has no #{heading}"
    end
  end

  test 'the code page lists the latest commits, by day, from GitHub' do
    covers_route 'GET /code'
    commit = lambda do |sha, message, date|
      { 'sha' => sha, 'html_url' => "https://github.com/symbiota-coop/dandelion/commit/#{sha}", 'commit' => { 'message' => message, 'author' => { 'date' => date } } }
    end
    commits = [commit.('abcdef1234567', 'Test the site pages', '2026-11-12T10:00:00Z'), commit.('1234567abcdef', 'Fix a typo', '2026-11-10T10:00:00Z')]
    requested = []
    Github.stub(:get, lambda { |path, params|
      requested << [path, params]
      commits
    }) do
      visit '/code'
      assert page.has_content?('Commits on Nov 12, 2026')
      assert page.has_link?('abcdef1', href: 'https://github.com/symbiota-coop/dandelion/commit/abcdef1234567')
      assert page.has_content?('Test the site pages')
      assert page.has_content?('Commits on Nov 10, 2026')
      assert page.has_content?('Fix a typo')
    end
    assert_equal [["repos/#{Github::REPO}/commits", { per_page: 20, page: 1 }]], requested
  end

  test '/docs opens the events docs, and the Zapier and MCP pages are the integrations page' do
    covers_route 'GET /docs', 'GET /docs/:slug'
    visit '/docs'
    assert page.has_css?('h1#events', text: 'Events')
    assert page.has_current_path?('/docs/events')

    visit '/docs/mcp'
    assert page.has_css?('h1#integrations', text: 'Zapier & MCP')
    assert page.has_current_path?('/docs/integrations')

    visit '/docs/organisations'
    assert page.has_css?('h1#organisations', text: 'Organisations')
  end

  test 'someone signed in asks us a question from the docs, which emails the founder from them' do
    covers_route 'GET /docs/ask', 'POST /docs/question', 'GET /docs/question'
    account = FactoryBot.create(:account, name: 'Quinn Questioner')
    sign_in(account)
    emails = with_env('FOUNDER_EMAIL' => 'founder@example.com') do
      recorded_emails do
        visit '/docs/ask'
        assert page.has_content?('Get an answer from a human')
        fill_in 'How can we help?', with: 'How do refunds work?'
        find('button[aria-label="Send"]').click
        assert page.has_content?("Thanks for your message. We'll get back to you as soon as possible.")
      end
    end

    assert_equal 1, emails.length
    email = emails.first
    assert_equal ['founder@example.com'], email.recipients
    assert_equal '[Question] Quinn Questioner', email.subject_line
    assert_equal account.email, email.reply_to_address
    assert_includes email.text, 'How do refunds work?'
    assert_includes email.text, "/u/#{account.username}"
  end

  test 'someone signed out sees how to reach us from the docs, but no question box' do
    covers_route 'GET /docs/ask'
    visit '/docs/ask'
    assert page.has_content?('Get an answer from a human')
    assert page.has_no_field?('How can we help?')
  end

  test 'someone with an organisation sends us feedback from their home page, which emails the founder' do
    covers_route 'POST /feedback', 'GET /feedback'
    create_organisation
    @account.set(name: 'Fern Feedback')
    sign_in(@account)
    emails = with_env('FOUNDER_EMAIL' => 'founder@example.com') do
      recorded_emails do
        visit '/'
        fill_in 'Give us feedback on Dandelion', with: 'I love the new checkout'
        find('button[aria-label="Send feedback"]').click
        assert page.has_content?('Thank you for your feedback!')
      end
    end

    assert_equal 1, emails.length
    email = emails.first
    assert_equal ['founder@example.com'], email.recipients
    assert_equal '[Feedback] Fern Feedback', email.subject_line
    assert_equal @account.email, email.reply_to_address
    assert_includes email.text, 'I love the new checkout'
  end

  test 'someone records their feedback as a voice note, checks the transcript and sends it to the founder' do
    covers_route 'POST /feedback/transcription', 'POST /feedback'
    create_organisation
    sign_in(@account)
    recorded = []
    transcribe = lambda do |audio, format:, **|
      recorded << { size: audio.size, format: format }
      'The new checkout is lovely'
    end
    emails = with_env('FOUNDER_EMAIL' => 'founder@example.com') do
      recorded_emails do
        OpenRouter.stub(:transcribe, transcribe) do
          visit '/'
          fake_microphone
          fill_in 'Give us feedback on Dandelion', with: 'Hello!'
          find('button[aria-label="Record a voice note"]').click
          assert page.has_content?('Recording 0:01')
          # Sending now would replace the form, and the Stop button with it
          assert page.has_css?('button[aria-label="Send feedback"][disabled]')
          find('button[aria-label="Stop recording"]').click
          assert page.has_field?('Give us feedback on Dandelion', with: "Hello!\n\nThe new checkout is lovely")
          find('button[aria-label="Send feedback"]').click
          assert page.has_content?('Thank you for your feedback!')
        end
      end
    end

    assert_equal 1, recorded.length
    assert_equal 'webm', recorded.first[:format]
    assert_operator recorded.first[:size], :>, 0
    assert_equal ['founder@example.com'], emails.last.recipients
    assert_match(/Hello!\r?\n\r?\nThe new checkout is lovely/, emails.last.text)
  end

  test 'a double click on Record starts one recording, which Stop ends, microphone and all' do
    covers_route 'POST /feedback/transcription'
    create_organisation
    sign_in(@account)
    recorded = []
    transcribe = lambda do |audio, **|
      recorded << audio.size
      'The new checkout is lovely'
    end
    OpenRouter.stub(:transcribe, transcribe) do
      visit '/'
      fake_microphone(hold: true)
      # Two clicks before the browser has answered the request for the microphone
      page.execute_script(<<~JS)
        var button = document.querySelector('button[aria-label="Record a voice note"]')
        button.click()
        button.click()
      JS
      assert_equal 1, page.evaluate_script('window.microphoneRequests.length')
      page.execute_script('window.microphoneRequests.forEach(function (allow) { allow() })')
      assert page.has_content?('Recording 0:01')
      find('button[aria-label="Stop recording"]').click
      assert page.has_field?('Give us feedback on Dandelion', with: 'The new checkout is lovely')
    end

    assert_equal(['ended'], page.evaluate_script(<<~JS))
      window.microphoneStreams.flatMap(function (stream) { return stream.getTracks() }).map(function (track) { return track.readyState })
    JS
    assert_equal 1, recorded.length
  end

  test "someone can send what they typed while the browser is still asking about the microphone, which is let go if they allow it later" do
    covers_route 'POST /feedback'
    create_organisation
    sign_in(@account)
    recorded = []
    transcribe = lambda do |audio, **|
      recorded << audio.size
      'The new checkout is lovely'
    end
    emails = with_env('FOUNDER_EMAIL' => 'founder@example.com') do
      recorded_emails do
        OpenRouter.stub(:transcribe, transcribe) do
          visit '/'
          fake_microphone(hold: true)
          count_media_recorders
          fill_in 'Give us feedback on Dandelion', with: 'I love the new checkout'
          find('button[aria-label="Record a voice note"]').click
          assert page.has_content?('Waiting for your microphone')
          assert page.has_css?('button[aria-label="Record a voice note"][disabled]')
          find('button[aria-label="Send feedback"]:not([disabled])').click
          assert page.has_content?('Thank you for your feedback!')

          # They answer the browser's question after all: the microphone is let go, and nothing is recorded
          assert_equal 1, page.evaluate_script('window.microphoneRequests.length')
          page.execute_script('window.microphoneRequests.forEach(function (allow) { allow() })')
          Timeout.timeout(5) do
            sleep 0.05 until page.evaluate_script(<<~JS) == ['ended']
              window.microphoneStreams.flatMap(function (stream) { return stream.getTracks() }).map(function (track) { return track.readyState })
            JS
          end
          assert_equal 0, page.evaluate_script('window.mediaRecorders')
        end
      end
    end

    assert_equal 1, emails.length
    assert_includes emails.first.text, 'I love the new checkout'
    assert_equal [], recorded
  end

  test 'a microphone allowed while the feedback is on its way is let go, and nothing is recorded or transcribed' do
    covers_route 'POST /feedback'
    create_organisation
    sign_in(@account)
    recorded = []
    transcribe = lambda do |audio, **|
      recorded << audio.size
      'The new checkout is lovely'
    end
    # Hold the feedback's POST until the microphone has been allowed
    send_to_founder = EmailHelper.method(:send_to_founder)
    reached = Queue.new
    release = Queue.new
    held = lambda do |**args|
      reached << true
      release.pop(timeout: 15)
      send_to_founder.call(**args)
    end
    emails = with_env('FOUNDER_EMAIL' => 'founder@example.com') do
      recorded_emails do
        OpenRouter.stub(:transcribe, transcribe) do
          EmailHelper.stub(:send_to_founder, held) do
            visit '/'
            fake_microphone(hold: true)
            count_media_recorders
            fill_in 'Give us feedback on Dandelion', with: 'I love the new checkout'
            find('button[aria-label="Record a voice note"]').click
            assert page.has_content?('Waiting for your microphone')
            find('button[aria-label="Send feedback"]:not([disabled])').click
            assert reached.pop(timeout: 10), 'the feedback never reached the server'

            # They allow the microphone while the feedback is still on its way: it's let go, and nothing is recorded
            assert_equal 1, page.evaluate_script('window.microphoneRequests.length')
            page.execute_script('window.microphoneRequests.forEach(function (allow) { allow() })')
            Timeout.timeout(5) do
              sleep 0.05 until page.evaluate_script(<<~JS) == ['ended']
                window.microphoneStreams.flatMap(function (stream) { return stream.getTracks() }).map(function (track) { return track.readyState })
              JS
            end
            assert_equal 0, page.evaluate_script('window.mediaRecorders')

            release << true
            assert page.has_content?('Thank you for your feedback!')
          end
        end
      end
    end

    assert_equal 1, emails.length
    assert_includes emails.first.text, 'I love the new checkout'
    assert_equal [], recorded
  end

  test 'the books and films pages list them newest first, by year' do
    covers_route 'GET /books', 'GET /films'
    LIBRARY_CACHE[:books] = [
      { slug: 'old-book', title: 'An Old Book', original_publication_year_or_year_published: '1950' },
      { slug: 'new-book', title: 'A New Book', original_publication_year_or_year_published: '2021' }
    ]
    LIBRARY_CACHE[:films] = [
      { slug: 'old-film', name: 'An Old Film', year: '1982', url: 'https://example.com/old-film' },
      { slug: 'new-film', name: 'A New Film', year: '2019', url: 'https://example.com/new-film' }
    ]

    visit '/books'
    assert page.has_content?('Books recommended by the Dandelion team')
    assert_equal ['2021', 'Before 1969'], all('h2.mt-5').map(&:text)
    assert_equal(['A New Book', 'An Old Book'], all('a[href^="/books/"] img').map { |img| img[:alt] })

    visit '/films'
    assert page.has_content?('Films recommended by the Dandelion team')
    assert_equal ['2019', 'Before 1989'], all('h2.mt-5').map(&:text)
    assert page.has_css?('a[href="https://example.com/new-film"] img[alt="A New Film"]')
  ensure
    LIBRARY_CACHE.delete(:books)
    LIBRARY_CACHE.delete(:films)
  end

  test "a location's page counts and lists the public events near it, not secret ones" do
    covers_route 'GET /locations/:name'
    Location.create!(name: 'Stockholm', query: 'Stockholm')
    create_event(name: 'Midsummer Dance', prices: [0])
    create_event(name: 'Secret Supper', prices: [0], secret: true, as: :secret_event)

    visit '/locations/Stockholm'
    assert page.has_content?('Check out 1 upcoming event near Stockholm on Dandelion')
    assert page.has_link?('Midsummer Dance')
    assert page.has_no_content?('Secret Supper')
    assert page.has_css?(%(a[aria-label="Map view"][href="/events?display=map&near=Stockholm&search=1"]), visible: :all)

    visit '/locations/Nowhere'
    assert page.has_content?("Hmm, we couldn't find that page.")
  end

  test 'recommended people are those someone went to events with, leaving out private profiles' do
    covers_route 'GET /recommendations/people'
    create_event(name: 'Breathwork Circle', start_time: 2.weeks.ago, end_time: 2.weeks.ago + 2.hours, prices: [0])
    alice = FactoryBot.create(:account, name: 'Alice Attendee', has_signed_in: true)
    bob = FactoryBot.create(:account, name: 'Bob Attendee', has_signed_in: true)
    hidden = FactoryBot.create(:account, name: 'Hana Hidden', has_signed_in: true, hidden: true)
    [alice, bob, hidden].each { |account| @event.tickets.create!(account: account, ticket_type: @event.ticket_types.first, payment_completed: true) }

    sign_in(alice)
    visit '/recommendations/people'
    assert page.has_link?('Bob Attendee', href: "/u/#{bob.username}")
    assert page.has_link?('Breathwork Circle')
    assert page.has_no_content?('Hana Hidden')
  end

  test "recommended events are public ones the people someone went to events with are going to" do
    covers_route 'GET /recommendations/events'
    create_event(name: 'Breathwork Circle', start_time: 2.weeks.ago, end_time: 2.weeks.ago + 2.hours, prices: [0])
    create_event(name: 'Sound Bath', prices: [0], as: :future_event)
    create_event(name: 'Secret Sound Bath', prices: [0], secret: true, as: :secret_event)
    alice = FactoryBot.create(:account, name: 'Alice Attendee', has_signed_in: true)
    bob = FactoryBot.create(:account, name: 'Bob Attendee', has_signed_in: true)
    [alice, bob].each { |account| @event.tickets.create!(account: account, ticket_type: @event.ticket_types.first, payment_completed: true) }
    [@future_event, @secret_event].each { |event| event.tickets.create!(account: bob, ticket_type: event.ticket_types.first, payment_completed: true) }

    sign_in(alice)
    visit '/recommendations/events'
    assert page.has_link?('Sound Bath', href: "/e/#{@future_event.slug}")
    assert page.has_no_content?('Secret Sound Bath')
  end

  test 'recommended events load their people and what they share in a few queries, however many there are' do
    create_event(name: 'Breathwork Circle', start_time: 2.weeks.ago, end_time: 2.weeks.ago + 2.hours, prices: [0])
    create_event(name: 'Sound Bath', prices: [0], as: :sound_bath)
    create_event(name: 'Ecstatic Dance', prices: [0], as: :ecstatic_dance)
    alice = FactoryBot.create(:account, name: 'Alice Attendee', has_signed_in: true)
    others = %w[Bob Carol Dave Erin].map { |name| FactoryBot.create(:account, name: "#{name} Attendee", has_signed_in: true) }
    ([alice] + others).each { |account| @event.tickets.create!(account: account, ticket_type: @event.ticket_types.first, payment_completed: true) }
    [@sound_bath, @ecstatic_dance].each do |event|
      others.each { |account| event.tickets.create!(account: account, ticket_type: event.ticket_types.first, payment_completed: true) }
    end
    alice.recommend_people!
    alice.recommend_events!
    assert_equal 2, alice.recommended_events.size

    sign_in(alice)
    commands = mongo_commands_during do
      visit '/recommendations/events'
      assert page.has_link?('Ecstatic Dance', href: "/e/#{@ecstatic_dance.slug}")
      assert page.has_link?('Sound Bath', href: "/e/#{@sound_bath.slug}")
    end

    assert_equal 2, page.all(:link, 'Erin Attendee').size
    assert page.has_css?('.d-none', text: 'Breathwork Circle', visible: :all)
    # Leaving out the signed-in account, which each request (the page's pagelets too) looks up
    account_finds = commands.count { |c| c['find'] == 'accounts' && c['filter'] != { '_id' => alice.id } }
    event_finds = commands.count { |c| c['find'] == 'events' && !c['filter'].key?('slug') }
    assert_operator account_finds, :<=, 3, "#{account_finds} account finds"
    assert_operator event_finds, :<=, 2, "#{event_finds} event finds"
  end

  test 'a referrer claims the reward for an organisation that has given enough to Dandelion, once' do
    covers_route 'GET /referrals', 'POST /referrals/:id/claim'
    admin = FactoryBot.create(:account, admin: true)
    referrer = FactoryBot.create(:account, name: 'Rita Referrer')
    create_organisation(name: 'Thriving Collective', referrer: referrer)
    @organisation.organisation_contributions.create!(amount: 200, currency: 'EUR', payment_completed: true)
    other = FactoryBot.create(:organisation, name: 'Fledgling Collective', referrer: referrer)

    sign_in(referrer)
    emails = recorded_emails do
      visit '/referrals'
      assert page.has_link?('Fledgling Collective')
      assert page.has_content?('you can claim a £100 reward')
      within(:xpath, "//div[contains(@class, 'card-body')][.//a[normalize-space()='Thriving Collective']]") { assert page.has_content?('£100 / £100') }
      within(:xpath, "//div[contains(@class, 'card-body')][.//a[normalize-space()='Thriving Collective']]") { click_link 'Claim reward' }
      assert page.has_content?("Your referral reward claim has been submitted, and we'll be in touch soon.")
    end

    assert_equal 1, emails.length
    assert_equal [admin.email], emails.first.recipients
    assert_equal '[Reward claim] Rita Referrer for Thriving Collective', emails.first.subject_line
    assert_equal referrer.id, @organisation.reload.reward_claimer_id
    assert_nil other.reload.reward_claimer_id
    within(:xpath, "//div[contains(@class, 'card-body')][.//a[normalize-space()='Thriving Collective']]") { assert page.has_button?('Claimed', disabled: true) }
    assert page.has_no_link?('Claim reward')
  end

  test 'collapsing the sidebar keeps it collapsed on the next page' do
    covers_route 'POST /sidebar'
    sign_in(FactoryBot.create(:account))
    visit '/contact'
    assert page.has_css?('#page-container:not(.page-sidebar-minified)')
    find('button[aria-label="Collapse or expand the sidebar"]').click
    assert page.has_css?('#page-container.page-sidebar-minified')
    # The page posts to /sidebar as it collapses: let that finish before leaving it
    Timeout.timeout(5) { sleep 0.05 until evaluate_script('jQuery.active').zero? }

    visit '/privacy'
    assert page.has_content?('Privacy Policy')
    assert page.has_css?('#page-container.page-sidebar-minified')
  end

  private

  # Counts the MediaRecorders the page makes in window.mediaRecorders
  def count_media_recorders
    page.execute_script(<<~JS)
      window.mediaRecorders = 0
      window.MediaRecorder = class extends window.MediaRecorder {
        constructor (...args) { super(...args); window.mediaRecorders++ }
      }
    JS
  end

  # A tone in place of a microphone, which headless Chrome hasn't got. Each stream it gives goes in
  # window.microphoneStreams; with hold, each request waits in window.microphoneRequests until it's called, as if the
  # person hadn't yet answered the browser's question
  def fake_microphone(hold: false)
    page.execute_script(<<~JS, hold)
      var hold = arguments[0]
      window.microphoneStreams = []
      window.microphoneRequests = []
      navigator.mediaDevices.getUserMedia = function () {
        return new Promise(function (resolve) {
          var allow = function () {
            var context = new AudioContext()
            var tone = context.createOscillator()
            var destination = context.createMediaStreamDestination()
            tone.connect(destination)
            tone.start()
            window.microphoneStreams.push(destination.stream)
            resolve(destination.stream)
          }
          window.microphoneRequests.push(allow)
          if (!hold) allow()
        })
      }
    JS
  end
end
