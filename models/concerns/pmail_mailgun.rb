module PmailMailgun
  extend ActiveSupport::Concern

  def analytics_available?
    sent_at && !mailable.is_a?(Event) && (gift? || organisation.mailgun_api_key)
  end

  def mailgun_credentials
    if gift?
      {
        api_key: ENV['MAILGUN_API_KEY'],
        api_host: ENV['MAILGUN_REGION'],
        domain: ENV['MAILGUN_PMAILS_HOST']
      }
    else
      {
        api_key: organisation.mailgun_api_key,
        api_host: (organisation.mailgun_region == 'EU' ? 'api.eu.mailgun.net' : 'api.mailgun.net'),
        domain: organisation.mailgun_domain
      }
    end
  end

  def mailgun_url
    return nil if gift?

    base_url = "https://#{organisation.mailgun_region == 'EU' ? 'app.eu.mailgun.com' : 'app.mailgun.com'}/mg/reporting/metrics"

    search_metrics = {
      dimensions: [],
      filter: {
        'AND' => [
          {
            attribute: 'tag',
            comparator: '=',
            values: [
              {
                label: id.to_s,
                value: id.to_s
              }
            ]
          }
        ]
      },
      includeSubaccounts: true,
      pagination: {
        limit: 10,
        skip: 0,
        sort: 'clicked_rate:desc'
      },
      metrics: %w[
        clicked_rate
        opened_rate
        delivered_rate
        unique_clicked_rate
        unique_opened_rate
      ],
      resolution: 'month'
    }

    start_date = sent_at
    end_date = Time.now

    date_range = {
      endDate: end_date.iso8601(3),
      startDate: start_date.iso8601(3)
    }

    params = {
      'reporting-search-metrics' => search_metrics.to_json,
      'reporting-search-metrics-date-range' => date_range.to_json
    }

    "#{base_url}?#{params.to_query}"
  end

  # The rates the mail's page shows, or nil if there are none to show
  def metrics
    credentials = mailgun_credentials
    return nil unless credentials[:api_key] && credentials[:domain]

    mg_client = Mailgun::Client.new credentials[:api_key], credentials[:api_host] # rubocop:disable Dandelion/MailgunDirect -- reads a newsletter's stats, sends nothing
    tags = Mailgun::Tags.new(mg_client)

    begin
      stats_data = tags.get_tag_stats(credentials[:domain], id, {
                                        event: %w[accepted delivered failed opened clicked unsubscribed complained stored],
                                        start: sent_at.to_i,
                                        resolution: 'month'
                                      })
    rescue Mailgun::CommunicationError
      return nil
    end

    # Every month's count together. Mailgun can leave out the unique ones
    total = ->(*path) { stats_data['stats'].sum { |month| month.dig(*path) || 0 } }

    delivered = total.call('delivered', 'total')
    opened = total.call('opened', 'total')
    return nil if opened.zero?

    # Suppressed addresses count as permanent failures, but weren't sent to
    suppressed = %w[suppress-bounce suppress-unsubscribe suppress-complaint].sum { |reason| total.call('failed', 'permanent', reason) }
    sent_count = delivered + total.call('failed', 'permanent', 'total') - suppressed
    # Opens can be recorded when nothing was delivered, so what each rate divides by can be zero too
    rate = ->(count, of) { sent_count > 0 && of > 0 ? (count.to_f / of * 100).round(2) : 0.0 }

    # In the order the page shows them
    {
      'delivered_rate' => rate.call(delivered, sent_count),
      'opened_rate' => rate.call(opened, delivered),
      'unique_opened_rate' => rate.call(total.call('opened', 'unique'), delivered),
      'clicked_rate' => rate.call(total.call('clicked', 'total'), delivered),
      'unique_clicked_rate' => rate.call(total.call('clicked', 'unique'), delivered)
    }
  end
end
