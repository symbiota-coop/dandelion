require_relative '../test_config'

# The rates a sent mail shows, worked out from Mailgun's stats for its tag
class PmailRatesTest < ActiveSupport::TestCase
  setup do
    create_organisation
    @organisation.set(mailgun_api_key: 'key-test', mailgun_domain: 'mg.example.com')
    @pmail = FactoryBot.create(:pmail, organisation: @organisation, recipient_kind: 'everyone')
    @pmail.set(requested_send_at: Time.now, sent_at: Time.now)
  end

  # One month of Mailgun's stats for a tag. suppressed is its bounces, unsubscribes and complaints, which bounced, the
  # other permanent failures, doesn't include
  def month_stats(delivered: 0, bounced: 0, suppressed: [0, 0, 0], opened: { 'total' => 0 }, clicked: { 'total' => 0 })
    {
      'accepted' => { 'incoming' => 0, 'outgoing' => 900, 'total' => 900 },
      'delivered' => { 'smtp' => delivered, 'http' => 0, 'optimized' => 0, 'total' => delivered },
      'failed' => {
        'temporary' => { 'espblock' => 7, 'total' => 7 },
        'permanent' => { 'suppress-bounce' => suppressed[0], 'suppress-unsubscribe' => suppressed[1], 'suppress-complaint' => suppressed[2],
                         'bounce' => bounced, 'delayed-bounce' => 0, 'webhook' => 0, 'optimized' => 0, 'total' => bounced + suppressed.sum }
      },
      'stored' => { 'total' => 0 },
      'opened' => opened,
      'clicked' => clicked,
      'unsubscribed' => { 'total' => 2 },
      'complained' => { 'total' => 1 }
    }
  end

  # The mail's metrics, with Mailgun answering with these months, or raising error, and what it was asked for in @asked
  def metrics_from(*months, error: nil)
    asked = @asked = []
    tags = Object.new
    tags.define_singleton_method(:get_tag_stats) do |domain, tag, options|
      asked << [domain, tag, options[:start]]
      raise error if error

      { 'stats' => months }
    end
    Mailgun::Tags.stub(:new, tags) { @pmail.metrics }
  end

  test 'the rates are of every month together, leave suppressed addresses out of those sent to, and count a missing unique count as none' do
    rates = metrics_from(
      month_stats(delivered: 100, bounced: 8, suppressed: [3, 4, 5], opened: { 'total' => 40, 'unique' => 30 }, clicked: { 'total' => 10 }),
      month_stats(delivered: 37, bounced: 5, suppressed: [1, 0, 0], opened: { 'total' => 11 }, clicked: { 'total' => 7, 'unique' => 5 })
    )

    assert_equal [['mg.example.com', @pmail.id, @pmail.sent_at.to_i]], @asked
    # 137 delivered of 150 sent to. As arrays, as the page shows them in this order
    assert_equal [['delivered_rate', 91.33], ['opened_rate', 37.23], ['unique_opened_rate', 21.9], ['clicked_rate', 12.41], ['unique_clicked_rate', 3.65]], rates.to_a
  end

  test 'the rates are zero when everyone was suppressed' do
    rates = metrics_from(month_stats(suppressed: [1, 1, 1], opened: { 'total' => 2, 'unique' => 1 }, clicked: { 'total' => 1, 'unique' => 1 }))
    assert_equal [['delivered_rate', 0.0], ['opened_rate', 0.0], ['unique_opened_rate', 0.0], ['clicked_rate', 0.0], ['unique_clicked_rate', 0.0]], rates.to_a
  end

  test 'the rates are zero when everything bounced but an open is recorded' do
    rates = metrics_from(month_stats(bounced: 3, opened: { 'total' => 2, 'unique' => 1 }))
    assert_equal [['delivered_rate', 0.0], ['opened_rate', 0.0], ['unique_opened_rate', 0.0], ['clicked_rate', 0.0], ['unique_clicked_rate', 0.0]], rates.to_a
  end

  test 'the rates are zero when more addresses were suppressed than failed, leaving none sent to, though some were delivered' do
    stats = month_stats(delivered: 2, suppressed: [1, 1, 1], opened: { 'total' => 2, 'unique' => 1 }, clicked: { 'total' => 1, 'unique' => 1 })
    [1, 0].each do |failed| # 0 and -1 sent to
      stats['failed']['permanent']['total'] = failed
      assert_equal [['delivered_rate', 0.0], ['opened_rate', 0.0], ['unique_opened_rate', 0.0], ['clicked_rate', 0.0], ['unique_clicked_rate', 0.0]], metrics_from(stats).to_a
    end
  end

  test 'there are no rates until something is opened, when Mailgun fails, or without its credentials' do
    opened = month_stats(delivered: 10, opened: { 'total' => 5, 'unique' => 5 })
    assert_equal 50.0, metrics_from(opened)['opened_rate']

    assert_nil metrics_from(month_stats(delivered: 10, clicked: { 'total' => 1, 'unique' => 1 }))
    assert_equal 1, @asked.size

    assert_nil metrics_from(error: Mailgun::CommunicationError.new('Mailgun is down'))
    assert_equal 1, @asked.size

    %i[mailgun_api_key mailgun_domain].each do |credential|
      value = @organisation[credential]
      @pmail.organisation.set(credential => nil)
      assert_nil metrics_from(opened), credential
      assert_empty @asked, credential
      @pmail.organisation.set(credential => value)
    end
  end
end
