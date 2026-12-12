require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")

# Feedback to us from the home page, typed or recorded as a voice note and transcribed
class FeedbackTest < ActiveSupport::TestCase
  include Capybara::DSL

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
          wait_for_microphone_tracks(['ended'])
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
    arrived = Queue.new
    answer = Queue.new
    send_to_founder = EmailHelper.method(:send_to_founder)
    # The feedback reaches us, but isn't answered until the test says
    held = lambda do |**args|
      arrived << true
      answer.pop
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
            assert_equal true, arrived.pop(timeout: 5)

            # They allow the microphone before the feedback has been answered: it's let go, and nothing records
            page.execute_script('window.microphoneRequests.forEach(function (allow) { allow() })')
            wait_for_microphone_tracks(['ended'])
            assert_equal 0, page.evaluate_script('window.mediaRecorders')
            # Nor can they start another recording while it's on its way
            find('button[aria-label="Record a voice note"]').click
            assert_equal 1, page.evaluate_script('window.microphoneRequests.length')

            answer << true
            assert page.has_content?('Thank you for your feedback!')
            assert_equal 0, page.evaluate_script('window.mediaRecorders')
            assert_equal 1, page.evaluate_script('window.microphoneRequests.length')
          end
        end
      ensure
        answer << true
      end
    end

    assert_equal 1, emails.length
    assert_includes emails.first.text, 'I love the new checkout'
    assert_equal [], recorded
  end

  test "if the feedback can't be sent, Record asks for the microphone again" do
    covers_route 'POST /feedback'
    create_organisation
    sign_in(@account)
    transcribe = ->(_audio, **) { 'The new checkout is lovely' }
    # Sending fails, as if our mail service were down
    refused = ->(**) { throw :halt, 503 }
    OpenRouter.stub(:transcribe, transcribe) do
      EmailHelper.stub(:send_to_founder, refused) do
        visit '/'
        fake_microphone(hold: true)
        count_media_recorders
        fill_in 'Give us feedback on Dandelion', with: 'I love the new checkout'
        find('button[aria-label="Record a voice note"]').click
        assert page.has_content?('Waiting for your microphone')
        find('button[aria-label="Send feedback"]:not([disabled])').click
        Timeout.timeout(5) do
          sleep 0.05 until page.evaluate_script(<<~JS)
            jQuery.active === 0 && !jQuery('#feedback-textarea').closest('form').data('submitting')
          JS
        end
        assert page.has_field?('Give us feedback on Dandelion', with: 'I love the new checkout')

        # The first request was dropped when they sent the form, so allowing it now records nothing
        page.execute_script('window.microphoneRequests.forEach(function (allow) { allow() })')
        wait_for_microphone_tracks(['ended'])
        assert_equal 0, page.evaluate_script('window.mediaRecorders')

        # But they can record now
        find('button[aria-label="Record a voice note"]').click
        assert page.has_content?('Waiting for your microphone')
        assert_equal 2, page.evaluate_script('window.microphoneRequests.length')
        page.execute_script('window.microphoneRequests[1]()')
        assert page.has_content?('Recording 0:01')
        find('button[aria-label="Stop recording"]').click
        assert page.has_field?('Give us feedback on Dandelion', with: "I love the new checkout\n\nThe new checkout is lovely")
      end
    end
    assert_equal 1, page.evaluate_script('window.mediaRecorders')
  end

  test 'a recording whose form has gone is let go without being transcribed' do
    covers_route 'GET /feedback'
    create_organisation
    sign_in(@account)
    recorded = []
    transcribe = lambda do |audio, **|
      recorded << audio.size
      'The new checkout is lovely'
    end
    OpenRouter.stub(:transcribe, transcribe) do
      visit '/'
      fake_microphone
      find('button[aria-label="Record a voice note"]').click
      assert page.has_content?('Recording 0:01')
      # The box reloads, as after sending, with the recording still going
      page.execute_script("jQuery('[data-pagelet-url=\"/feedback\"]').load('/feedback')")
      assert page.has_content?('Thank you for your feedback!')
      wait_for_microphone_tracks(['ended'])
      Timeout.timeout(5) { sleep 0.05 until page.evaluate_script('jQuery.active').zero? }
    end

    assert_equal [], recorded
  end

  private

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

  # Counts in window.mediaRecorders each MediaRecorder the page makes
  def count_media_recorders
    page.execute_script(<<~JS)
      window.mediaRecorders = 0
      window.MediaRecorder = class extends window.MediaRecorder {
        constructor (...args) { super(...args); window.mediaRecorders++ }
      }
    JS
  end

  # Waits until the fake microphone's tracks are in these states ('live' or 'ended')
  def wait_for_microphone_tracks(states)
    Timeout.timeout(5) do
      sleep 0.05 until page.evaluate_script(<<~JS) == states
        window.microphoneStreams.flatMap(function (stream) { return stream.getTracks() }).map(function (track) { return track.readyState })
      JS
    end
  end
end
