require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")

# The nightly email to site admins about GET transactions whose p99 over the last 24 hours was slow (Trace.slow_gets)
class SlowPagesAlertTest < ActiveSupport::TestCase
  setup { Trace.collection.indexes.create_one(Trace::SUMMARY_INDEX) } # Trace.summary hints it

  def create_traces(name, *durations_ms, xhr: false, created_at: 1.hour.ago)
    durations_ms.each { |ms| Trace.create!(name: name, xhr: xhr, duration_ms: ms, started_at: created_at, created_at: created_at) }
  end

  def slow_names
    Trace.slow_gets.map { |summary| summary[:name] }
  end

  test 'the threshold is 3s for one request, falling evenly to 2s for 100 or more' do
    assert_equal 3000, Trace.slow_threshold_ms(1)
    assert_in_delta 2500, Trace.slow_threshold_ms(50.5)
    assert_equal 2000, Trace.slow_threshold_ms(100)
    assert_equal 2000, Trace.slow_threshold_ms(5000)
  end

  test 'a single request is slow over 3s, not over 2s' do
    create_traces('GET /over', 3100)
    create_traces('GET /under', 2900)
    assert_equal ['GET /over'], slow_names
  end

  test 'with 100 requests or more the p99 is slow over 2s, but one slow request among them is not' do
    create_traces('GET /often', *([100] * 95), *([2200] * 5))
    create_traces('GET /once', *([100] * 199), 9000)
    assert_equal ['GET /often'], slow_names
  end

  test 'only GETs of the last 24 hours count, and not the stats pages' do
    create_traces('GET /recent', 5000)
    create_traces('GET /old', 5000, created_at: 25.hours.ago)
    create_traces('POST /recent', 5000)
    create_traces('GET /stats/transactions', 5000)
    assert_equal ['GET /recent'], slow_names
  end

  test 'older requests to a slow page are left out of its count' do
    create_traces('GET /e/:slug', 5000)
    create_traces('GET /e/:slug', *([100] * 200), created_at: 25.hours.ago)
    assert_equal([1], Trace.slow_gets.map { |summary| summary[:count] })
  end

  test 'a page and its XHR requests are judged apart' do
    create_traces('GET /e/:slug', 5000, xhr: true)
    create_traces('GET /e/:slug', *([100] * 150))
    assert_equal([true], Trace.slow_gets.map { |summary| summary[:xhr] })
  end

  test 'site admins are emailed the slow pages, slowest first, and nobody is when none is slow' do
    admin = FactoryBot.create(:account, admin: true)
    FactoryBot.create(:account)
    sent = []
    Mailer.stub(:deliver, ->(**email) { sent << email }) do
      create_traces('GET /fast', 100)
      Trace.notify_slow_gets
      assert_empty sent

      create_traces('GET /slow', 3500)
      create_traces('GET /e/:slug', 6000, xhr: true)
      Trace.notify_slow_gets
    end
    assert_equal 1, sent.length
    assert_equal [admin.id], sent.first[:to].pluck(:id)
    assert_match(%r{GET /e/:slug \(XHR\): p99 6\.0s.*GET /slow: p99 3\.5s}m, sent.first[:text])
    assert_includes sent.first[:text], '/stats/traces?name=GET+%2Fe%2F%3Aslug&xhr=1'
    refute_includes sent.first[:text], '/fast'
  end
end
