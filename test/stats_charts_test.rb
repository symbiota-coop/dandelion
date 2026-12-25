require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")

# What the charts on /stats/charts and the stats pages count, worked out in StatsHelper rather than their templates
class StatsChartsTest < ActiveSupport::TestCase
  def chart_helpers
    Dandelion::App.new!
  end

  def month_label(time)
    "#{Date::MONTHNAMES[time.month]} #{time.year}"
  end

  test 'monthly counts count what was created each month, and nothing before the first month' do
    create_organisation
    last_month = 1.month.ago.utc.beginning_of_month + 1.day
    2.times { FactoryBot.create(:event, organisation: @organisation).set(created_at: last_month) }
    FactoryBot.create(:event, organisation: @organisation).set(created_at: 3.years.ago)

    counts = chart_helpers.monthly_counts(@organisation.events, months_ago: 12)

    assert_equal 13, counts.size
    assert_equal 2, counts[month_label(last_month)]
    assert_equal 0, counts.values.first
    assert_equal 2, counts.values.sum
  end

  test "the lead organisation's share is its events as a percentage of everyone else's, and 0 when either made none" do
    lead = FactoryBot.create(:organisation)
    other = FactoryBot.create(:organisation)
    last_month = 1.month.ago.utc.beginning_of_month + 1.day
    FactoryBot.create(:event, organisation: lead).set(created_at: last_month)
    4.times { FactoryBot.create(:event, organisation: other).set(created_at: last_month) }
    FactoryBot.create(:event, organisation: lead).set(created_at: 2.months.ago.utc.beginning_of_month + 1.day)

    # The lead organisation is the one LEAD_ORG_SLUG names, which tests don't set
    share = Organisation.stub(:lead, lead) { chart_helpers.lead_organisation_share_by_month }

    assert_equal 25, share[month_label(last_month)]
    assert_equal 0, share[month_label(2.months.ago.utc)]
  end

  test 'active organisations are those with an order with a value on their events that month' do
    create_organisation
    quiet = FactoryBot.create(:organisation)
    last_month = 1.month.ago.utc.beginning_of_month + 1.day
    event = create_event
    quiet_event = FactoryBot.create(:event, organisation: quiet)
    2.times { event.orders.create!(account: FactoryBot.create(:account), currency: 'GBP', value: 10).set(created_at: last_month) }
    quiet_event.orders.create!(account: FactoryBot.create(:account), currency: 'GBP').set(created_at: last_month, value: nil)

    assert_equal 1, chart_helpers.active_organisations_by_month[month_label(last_month)]
  end

  test 'monthly contribution entries read the cached totals, with any breakdown' do
    Fragment.create!(key: 'monthly_contributions', expires: 1.day.from_now,
                     value: [['May 2026', '120', { 'direct_stripe_charges' => '100' }], ['June 2026', 80]].to_json)

    entries = MonthlyContributionsCalculator.entries

    assert_equal [{ month: 'May 2026', total: 120, breakdown: { 'direct_stripe_charges' => 100 } },
                  { month: 'June 2026', total: 80, breakdown: {} }], entries
  end

  test "the traces filter offers each transaction's name once, A to Z" do
    ['GET /z', 'GET /a', 'GET /z'].each { |name| Trace.create!(name: name, started_at: Time.now) }

    assert_equal ['GET /a', 'GET /z'], Trace.names
  end
end
