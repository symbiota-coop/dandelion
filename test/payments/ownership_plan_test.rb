require_relative '../test_config'

# The plan for friends to buy B shares in the company behind Dandelion (OwnershipPlan, /stats/ownership), worked out
# from the monthly_contributions fragment. Tests convert pounds at 12.5 kr (FixedExchangeRatesInTests)
class PaymentsOwnershipPlanTest < ActiveSupport::TestCase
  include Capybara::DSL

  # The fragment's rows for the 24 complete months before this one, the first 12 at `before` pounds and the last 12
  # at `after`, then this month so far at `this_month`
  def monthly_rows(before:, after:, this_month: 9_999, months: 24)
    today = Time.now.utc.to_date
    this_month_start = Date.new(today.year, today.month, 1)
    rows = (1..months).to_a.reverse.map do |n|
      pounds = n > 12 ? before : after
      [MonthlyContributionsCalculator.month_label(this_month_start << n), pounds, {}]
    end
    rows + [[MonthlyContributionsCalculator.month_label(this_month_start), this_month, {}]]
  end

  test 'values the company at the multiple times next year revenue, from the last 3 months and the last 12 months growth' do
    plan = OwnershipPlan.new(monthly_rows(before: 1_000, after: 1_500), multiple: 3, raise_amount: 250_000)

    assert_equal true, plan.enough_data?
    assert_in_delta 12.5, plan.kr_per_pound
    # The month under way is left out
    assert_equal 24, plan.months.length
    assert_equal MonthlyContributionsCalculator.month_label(Time.now.utc.to_date << 1), plan.months.last.first
    # R₀ = £4,500 × 4 × 12.5
    assert_in_delta 225_000, plan.revenue
    assert_in_delta 0.5, plan.growth
    # V = 3 × 225,000 × 1.5
    assert_in_delta 1_012_500, plan.valuation
    assert_in_delta 250_000 / 1_262_500.0, plan.friends_share
    assert_in_delta 506_250, plan.max_raise
  end

  test 'the salary, running costs, the gap the buffer pays and when growth closes it' do
    plan = OwnershipPlan.new(monthly_rows(before: 1_000, after: 1_500), multiple: 3, raise_amount: 250_000)

    assert_in_delta 660_400 * 1.3142, plan.salary_cost
    assert_in_delta (660_400 * 1.3142) + 180_000, plan.costs
    assert_in_delta plan.costs - 225_000, plan.gap
    assert_in_delta 250_000 / plan.gap, plan.years_covered
    # 225,000 × 1.5^(t/12) reaches costs of about 1,047,898 after 45.5 months
    assert_equal 46, plan.months_to_break_even
  end

  test 'the founder keeps most votes with A shares of 10 votes each' do
    plan = OwnershipPlan.new(monthly_rows(before: 1_000, after: 1_500), multiple: 3, raise_amount: 250_000)
    founder = 1_012_500 / 1_262_500.0

    assert_in_delta founder, plan.founder_share
    assert_in_delta (founder * 10) / ((founder * 10) + (1 - founder)), plan.founder_votes
  end

  test 'growth is capped at 100% a year, and is nothing without a year before to compare' do
    assert_in_delta 1.0, OwnershipPlan.new(monthly_rows(before: 1_000, after: 3_000)).growth
    assert_in_delta 2.0, OwnershipPlan.new(monthly_rows(before: 1_000, after: 3_000)).growth_last_12_months
    assert_in_delta 0.0, OwnershipPlan.new(monthly_rows(before: 0, after: 1_500)).growth
  end

  test 'needs 24 complete months' do
    assert_equal false, OwnershipPlan.new(monthly_rows(before: 1_000, after: 1_500, months: 23)).enough_data?
  end

  test 'a site admin sees the plan worked out from the monthly revenue, and tries another raise' do
    covers_route 'GET /stats/ownership'
    Fragment.create!(key: 'monthly_contributions', expires: 1.day.from_now, value: monthly_rows(before: 1_000, after: 1_500).to_json)
    sign_in(FactoryBot.create(:account, admin: true))

    visit '/stats/ownership'
    figures = page.find('#ownership-figures')
    assert figures.has_content?('225,000 kr a year')
    assert figures.has_content?('50%')
    assert figures.has_content?('1.0 million kr')
    # A raise of 750,000 kr at about 1.0 million kr
    assert figures.has_content?('42.6%')
    assert page.has_css?('canvas#ownership-revenue-chart')
    assert page.has_css?('canvas#ownership-shares-chart')
    assert page.has_css?('canvas#ownership-waterfall-chart')
    assert page.has_css?('#ownership-raises tr', text: /500,000 kr\s+33\.1%/)

    fill_in 'raise', with: '250000'
    click_on 'Update'
    assert page.has_css?('#ownership-figures', text: '19.8%')
    assert page.has_css?('#ownership-raises tr.table-active', text: '250,000 kr')
  end

  test 'without two years of revenue the page says what it needs' do
    covers_route 'GET /stats/ownership'
    Fragment.create!(key: 'monthly_contributions', expires: 1.day.from_now, value: monthly_rows(before: 1_000, after: 1_500, months: 6).to_json)
    sign_in(FactoryBot.create(:account, admin: true))

    visit '/stats/ownership'
    assert page.has_content?('This needs 24 complete months of revenue')
    assert page.has_no_css?('canvas')
  end
end
