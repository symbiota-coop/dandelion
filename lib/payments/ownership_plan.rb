# The plan for friends to buy B shares in the company behind Dandelion (/stats/ownership): what the company is worth,
# what a raise buys them, and how long it keeps the founder's salary paid. It's worked out from Dandelion's monthly
# revenue as MonthlyContributionsCalculator keeps it (Stripe's charges and Connect application fees, after Stripe's
# fees, in pounds), in kronor at today's rate, with the 2026 Swedish figures below
class OwnershipPlan
  # The salary at which state income tax starts (brytpunkt), kr a year, and the employer's contributions on top of it
  BRYTPUNKT = 660_400
  EMPLOYER_CONTRIBUTIONS = 0.3142
  # Hosting, the database and Google services, kr a month
  RUNNING_COSTS_MONTHLY = 15_000
  # Split across all shares, the yearly dividend taxed at 20% under the 3:12 rules (grundbelopp)
  GRUNDBELOPP = 322_400
  CORPORATE_TAX = 0.206
  # A shares carry 10 votes, B shares 1, the most Swedish company law allows
  VOTES_PER_A_SHARE = 10
  # Next year's growth is taken as the last 12 months', at most this
  MAX_GROWTH = 1.0
  DEFAULT_MULTIPLE = 3
  DEFAULT_RAISE = 750_000
  RAISE_OPTIONS = [500_000, 750_000, 1_000_000, 1_500_000].freeze
  MULTIPLES = [3, 4, 5].freeze
  GROWTHS = [0.25, 0.75, 1.0].freeze
  # Months of revenue the plan needs: two years, to compare the last 12 months with the 12 before
  MONTHS_NEEDED = 24

  attr_reader :months, :multiple, :raise_amount, :kr_per_pound

  def self.from_fragment(multiple: DEFAULT_MULTIPLE, raise_amount: DEFAULT_RAISE)
    fragment = Fragment.find_by(key: 'monthly_contributions')
    new(fragment&.value ? JSON.parse(fragment.value) : [], multiple: multiple, raise_amount: raise_amount)
  end

  # rows are the fragment's: [month label, pounds, breakdown]. The month under way is left out, as it isn't over
  def initialize(rows, multiple: DEFAULT_MULTIPLE, raise_amount: DEFAULT_RAISE, today: Time.now.utc.to_date)
    current_month = MonthlyContributionsCalculator.month_label(Date.new(today.year, today.month, 1))
    @months = rows.reject { |row| row[0] == current_month }.last(MONTHS_NEEDED).map { |row| [row[0], row[1].to_f] }
    @multiple = multiple
    @raise_amount = raise_amount
    @kr_per_pound = Money.new(100, 'GBP').exchange_to('SEK').to_f
  end

  def enough_data?
    months.length >= MONTHS_NEEDED
  end

  def kr(pounds)
    pounds * kr_per_pound
  end

  def monthly_revenue_kr
    months.map { |label, pounds| [label, kr(pounds).round] }
  end

  def last_three_months_pounds
    months.last(3).sum { |_, pounds| pounds }
  end

  def last_12_months_pounds
    months.last(12).sum { |_, pounds| pounds }
  end

  def previous_12_months_pounds
    months.first(months.length - 12).last(12).sum { |_, pounds| pounds }
  end

  # R₀: the last 3 months' revenue × 4, kr a year
  def revenue
    kr(last_three_months_pounds * 4)
  end

  def growth_last_12_months
    (last_12_months_pounds / previous_12_months_pounds) - 1 if previous_12_months_pounds.positive?
  end

  # g: next year's growth
  def growth
    [growth_last_12_months || 0, MAX_GROWTH].min
  end

  def revenue_after(years, growth_rate = growth)
    revenue * ((1 + growth_rate)**years)
  end

  # V = m × R₀ × (1 + g)
  def valuation(multiple_used = multiple, growth_rate = growth)
    multiple_used * revenue_after(1, growth_rate)
  end

  def salary_cost
    BRYTPUNKT * (1 + EMPLOYER_CONTRIBUTIONS)
  end

  def running_costs
    RUNNING_COSTS_MONTHLY * 12
  end

  def costs
    salary_cost + running_costs
  end

  # What the buffer pays each year while revenue is below costs
  def gap
    [costs - revenue, 0].max
  end

  def friends_share(amount = raise_amount)
    amount / (valuation + amount)
  end

  def founder_share(amount = raise_amount)
    1 - friends_share(amount)
  end

  def founder_votes(amount = raise_amount)
    a_votes = founder_share(amount) * VOTES_PER_A_SHARE
    a_votes / (a_votes + friends_share(amount))
  end

  # Friends must hold less than a third of the shares, so they can't block changes to the articles
  def max_raise
    valuation / 2
  end

  def years_covered(amount = raise_amount)
    amount / gap if gap.positive?
  end

  # When revenue, growing at g, first covers costs
  def months_to_break_even
    return 0 unless gap.positive?
    return unless growth.positive?

    (Math.log(costs / revenue) / Math.log(1 + growth) * 12).ceil
  end

  # Revenue a month for the next months, growing at g from the last 3 months' average
  def projected_monthly_revenue(months_ahead)
    monthly = revenue / 12
    (1..months_ahead).map { |n| (monthly * ((1 + growth)**(n / 12.0))).round }
  end

  def profit_after(years)
    revenue_after(years) - costs
  end

  # A year's dividend to the friends, if a share of profit after corporate tax is paid out
  def friends_dividend_after(years, payout: 0.5)
    [profit_after(years), 0].max * (1 - CORPORATE_TAX) * payout * friends_share
  end

  def founder_low_taxed_room
    GRUNDBELOPP * founder_share
  end

  # Profit after salary and running costs that fills the founder's low-taxed room, whatever their share
  def profit_for_low_taxed_room
    GRUNDBELOPP / (1 - CORPORATE_TAX)
  end
end
