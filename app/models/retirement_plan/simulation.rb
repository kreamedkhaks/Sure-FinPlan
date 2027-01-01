# The retirement planner's year-by-year projection.
#
# Pure, like RetirementPlan::Projection: every input is handed in, the
# reference date among them, and nothing here reads the clock, the database or
# the current request.
#
# One row per calendar year, from the reference date's year to the year the
# plan's owner reaches the end age. Within it money moves month by month: a
# month's withdrawal comes out as it starts, what is left grows, and its
# contribution goes in as it ends:
#
#   V(m + 1) = (V(m) - W / 12) * (1 + r)^(1/12) + C / 12
#
# What stays yearly is what a year is the measure of: tax, required
# withdrawals, and inflation, which moves every amount on once a year. Months
# that move the same money are worked out together: see RetirementPlan::Stretch.
#
# Every month is a twelfth of a year, and a part of a month its days' share of
# that. The first year counts only the part of it left from the reference date,
# the date itself included. A one-off is a single payment: it comes whole, as
# its month starts, or as the year does without one.
#
# Before retirement the contribution is what the user saves after today's
# spending (`savings`, a RetirementPlan::Savings, works it out year by year
# when it changes along the way), so the seeded streams (today's living costs and loan repayments)
# stay out of it, while streams the user adds move it: an expense comes off
# it, income adds to it, and what the contribution cannot cover comes out of
# the portfolio. From the retirement year, W is spending less income, never
# below zero, and income beyond spending is reinvested as C.
#
# Retirement starts on 1 January of `retirement_year`, or on `retirement_on`
# when given. The retirement year is then two stretches: the months before the
# date save, as a saving year does, and those from it on are retired.
#
# `expected_annual_return` is the compound annual return before inflation.
# Amounts are in the money of a date: the contribution in the reference
# date's, a stream in its `valued_on` date's (the reference date when nil).
# Those marked `indexed` grow with `inflation_rate` from that date, a stream
# with a `growth_rate` by that much more, or less, a year.
# `end_value_real` is the end value in money of the reference date.
#
# With `accounts`, a RetirementPlan::AccountPool and what each of its accounts
# holds, the portfolio is those accounts, each at its own rate. A row then has
# early withdrawal penalties in its withdrawal and fees off its growth, and a
# year runs short when the accounts within reach cannot pay for it.
#
# With `taxes`, a RetirementPlan::Taxes, income that carries a `treatment` is
# before tax, and each year pays the tax on it and on what it takes out of the
# accounts, or of savings split as `savings_mix`: see
# RetirementPlan::TaxedFlows. W and C are then what is left to move once it is
# paid. With `health`, a RetirementPlan::HealthCosts, streams with a `coverage`
# get what the year's income changes about their price.
class RetirementPlan::Simulation
  # What goes from an income into one account. `own` and `employer` are shares of
  # the stream's amount, and `always` whether theirs goes in when the year
  # doesn't save as much. `pretax` says theirs goes in before tax, which with a
  # `relief_rate` the amount already has the saving of in it. `rule` is a limit of
  # RetirementPlan::ContributionLimits, and `yearly_limit` one in today's money.
  # `earner` is whose pay it is, as RetirementPlan::Stream::EARNERS has them. A
  # nil `account_id` leaves the account to the pool.
  Contribution = Data.define(:account_id, :own, :employer, :always, :pretax, :relief_rate, :earner, :rule, :yearly_limit, :roth_employer, :roth_catch_up) do
    def initialize(own:, account_id: nil, employer: 0, always: false, pretax: true, relief_rate: 0, earner: 0, rule: nil, yearly_limit: nil, roth_employer: false, roth_catch_up: false)
      super(account_id:, own: own.to_d, employer: employer.to_d, always:, pretax:, relief_rate: relief_rate.to_d, earner:, rule:, yearly_limit: yearly_limit&.to_d, roth_employer:, roth_catch_up:)
    end
  end

  # A span of spending or income. `start_year` nil runs from the
  # reference year; `end_year` nil runs to the end age. It runs from the start
  # of `start_month` to the end of `end_month`, the whole of both years when
  # they are nil. A one-off, paid or
  # received, falls in its start year, and with `every_years` again each time
  # that many years have passed, up to its end year. `seeded` marks a stream
  # seeded from today's spending and loans, which the contribution already
  # pays for until retirement, and `repayment` one that pays off a loan.
  #
  # `start_link` and `end_link` tie an end to a milestone, as [ id, edge,
  # offset in years ]. RetirementPlan::Timeline puts years in their place
  # before a simulation reads the stream.
  #
  # `contributions` are the Contributions that go from an income into accounts.
  #
  # `part_time` is a stretch of years on a share of the amount, and `working`
  # marks income that stops the day its owner retires: of a retirement year
  # split at a date, it is paid for the days before it. `treatment` says how
  # income is taxed when its amount is before tax. `coverage` marks an expense as
  # health insurance: :marketplace or :medicare. `id` is the plan's line it
  # comes from. `purchase` is a PurchaseSchedule::Pending, whose own lines take
  # this one's place once its milestones are settled.
  Stream = Data.define(:kind, :annual_amount, :start_year, :end_year, :indexed, :valued_on, :seeded, :growth_rate, :every_years, :repayment, :start_link, :end_link, :part_time, :working, :treatment, :contributions, :start_month, :end_month, :id, :coverage, :flexible_percent, :purchase) do
    def initialize(kind:, annual_amount:, start_year: nil, end_year: nil, indexed: true, valued_on: nil, seeded: false, growth_rate: 0, every_years: nil,
                   repayment: false, start_link: nil, end_link: nil, part_time: nil, working: false, treatment: nil, contributions: [], start_month: nil, end_month: nil, id: nil, coverage: nil, flexible_percent: nil, purchase: nil)
      super(kind: kind.to_s, annual_amount: annual_amount.to_d, start_year:, end_year:, indexed:, valued_on:, seeded:, growth_rate: growth_rate.to_d, every_years:,
            repayment:, start_link:, end_link:, part_time:, working:, treatment:, contributions:, start_month:, end_month:, id:, coverage:, flexible_percent:, purchase:)
    end

    def linked?
      start_link.present? || end_link.present? || part_time&.linked? || purchase.present?
    end

    def one_off?
      kind.in?(%w[one_off one_off_income])
    end

    # Whether any of a year has it.
    def active_in?(year, first_year)
      from = start_year || (first_year if one_off?)
      return false if (from && year < from) || (end_year && year > end_year)
      return true unless one_off?
      return year == from unless every_years

      ((year - from) % every_years).zero? && (year != end_year || (start_month || 1) <= (end_month || 12))
    end

    # Whether a month of a year it is active in has it. A one-off is asked for
    # its year alone.
    def covers?(year, month)
      (year != start_year || month >= (start_month || 1)) && (year != end_year || month <= (end_month || 12))
    end

    # The months of a year that it changes in, but for the first.
    def changes_in(year)
      return [ start_month ].compact - [ 1 ] if one_off?

      months = [ (start_month if year == start_year), (end_month + 1 if end_month && year == end_year) ]
      months.push((part_time.from_month if year == part_time.from), (part_time.to_month + 1 if part_time.to_month && year == part_time.to)) if part_time
      months.compact.uniq - [ 1, 13 ]
    end

    # The part of a year it is active in that has it.
    def share_of(year)
      return 1 if one_off?

      from = year == start_year ? start_month || 1 : 1
      to = year == end_year ? end_month || 12 : 12
      BigDecimal([ to - from + 1, 0 ].max) / 12
    end

    # What the amount grows by a year.
    def yearly_growth(inflation_rate)
      RetirementPlan::Simulation.growth_against(inflation_rate, growth_rate)
    end
  end

  # A rate on top of inflation, or below it. Kept above -100%, where it would
  # leave nothing to grow.
  def self.growth_against(inflation_rate, growth_rate)
    growth_rate.zero? ? inflation_rate : [ inflation_rate + growth_rate, BigDecimal("-0.99") ].max
  end

  # The last year from `first_year` up to `last_year` with spending: an
  # expense counted in it, or a one-off paid in it. Nil when there is none.
  # Spending before `first_year` is behind the plan and funds nothing.
  # Retiring after this year there is nothing to fund, so any such retirement
  # would last on no money at all.
  def self.last_spending_year(streams, last_year, first_year:)
    streams.filter_map do |stream|
      year = case stream.kind
      when "expense"
        [ stream.end_year || last_year, last_year ].min if stream.start_year.nil? || stream.start_year <= last_year
      when "one_off"
        last_payment_year(stream, last_year) if stream.start_year && stream.start_year <= last_year
      end
      year if year && year >= first_year
    end.max
  end

  def self.last_payment_year(stream, last_year)
    return stream.start_year unless stream.every_years

    until_year = [ stream.end_year || last_year, last_year ].min
    until_year -= 1 if until_year == stream.end_year && !stream.covers?(until_year, stream.start_month || 1)
    until_year - (until_year - stream.start_year) % stream.every_years
  end
  private_class_method :last_payment_year

  # The streams with each indexed amount carried from its valuation date to
  # `as_of`, so the many simulations the solver and Monte Carlo build from
  # one set of streams skip that step.
  def self.value_streams_on(streams, as_of:, inflation_rate:)
    factors = {}
    streams.map do |stream|
      next stream if !stream.indexed || stream.valued_on.nil? || stream.valued_on == as_of

      rate = stream.yearly_growth(inflation_rate.to_d)
      factor = factors[[ stream.valued_on, rate ]] ||= inflation_between(stream.valued_on, as_of, rate)
      stream.with(annual_amount: stream.annual_amount * factor, valued_on: as_of)
    end
  end

  # Inflation from one date to another.
  def self.inflation_between(from, to, inflation_rate)
    years = year_position(to) - year_position(from)
    years.frac.zero? ? (1 + inflation_rate)**years.to_i : (1 + inflation_rate).power(years, 20)
  end

  # A date in years, each month a twelfth of one, so that 31 December to 1
  # January is a day and half a year is six months whichever half it is.
  def self.year_position(date)
    date.year + (date.month - 1 + BigDecimal(date.day - 1) / date.end_of_month.day) / 12
  end

  # Balances are kept to this many places, so that their digits don't pile up.
  VALUE_PLACES = 16
  # Parts of a year closer than this differ only by rounding.
  SAME_TIME = BigDecimal("0.000000001")
  # A `share` of a year, from its `month`, all of it `retired` or none.
  Span = Data.define(:share, :retired, :month)

  Row = Data.define(:year, :age, :start_value, :contribution, :withdrawal, :growth, :end_value, :end_value_real)

  # One month of a Row. `short` is what it needed and could not take out.
  Month = Data.define(:year, :month, :contribution, :withdrawal, :growth, :end_value, :end_value_real, :short)

  attr_reader :as_of, :retirement_year, :retirement_on, :birth_year, :end_age
  # When each milestone happens, by id: RetirementPlan::Timeline::Moment. One
  # that never does is not in it.
  attr_reader :moments
  attr_reader :accounts

  # `paid_in` is what was paid into each layered account, as the pool takes it.
  # `strategy` is a RetirementPlan::TaxStrategy, read only with `taxes`.
  Accounts = Data.define(:pool, :balances, :paid_in, :strategy) do
    def initialize(pool:, balances:, paid_in: {}, strategy: nil)
      super
    end

    def with_return_step(step)
      with(pool: pool.with_return_step(step))
    end

    def with_moments(moments)
      strategy&.linked? ? with(strategy: strategy.with_moments(moments)) : self
    end
  end

  def initialize(as_of:, current_assets:, annual_contribution:, expected_annual_return:, inflation_rate:, streams:, retirement_year:, birth_year:, end_age:, retirement_on: nil, savings: nil, moments: {}, accounts: nil, taxes: nil, health: nil, savings_mix: nil, limits: nil)
    @as_of = as_of.to_date
    @current_assets = current_assets.to_d
    @annual_contribution = annual_contribution.to_d
    @savings = savings
    @moments = moments
    @accounts = accounts&.with_moments(moments)
    @taxes = taxes&.with_moments(moments)
    @health = health.with_taxes(@taxes) if health && taxes && streams.any?(&:coverage)
    # Its limits are something a strategy can aim for without any insurance.
    @strategy_health = health&.with_taxes(@taxes) if @taxes
    @savings_mix = savings_mix
    @limits = limits
    @return_rate = expected_annual_return.to_d
    @inflation_rate = inflation_rate.to_d
    @streams = streams
    @retirement_year = retirement_year
    @retirement_on = retirement_on
    raise ArgumentError, "the retirement date #{retirement_on} is not in the retirement year #{retirement_year}" if retirement_on && retirement_on.year != retirement_year
    @birth_year = birth_year
    @end_age = end_age
    raise ArgumentError, "the end-age year #{last_year} is before the reference year #{first_year}" if last_year < first_year
  end

  def first_year
    as_of.year
  end

  def last_year
    birth_year + end_age
  end

  def rows
    @rows ||= build_rows
  end

  def survives?
    depletion_year.nil?
  end

  # The first year whose withdrawal the portfolio cannot meet.
  def depletion_year
    rows
    @depletion_year
  end

  def depletion_age
    depletion_year && depletion_year - birth_year
  end

  # Each year's RetirementPlan::Stretches, once its tax is paid.
  # RetirementPlan::MonteCarlo replays them under varying returns; with `taxes`
  # they carry the tax of the expected path.
  def stretches
    @stretches ||= @taxes ? taxed_flows.flows : years.map { |year| year.stretches }
  end

  # Each year's [contribution, withdrawal].
  def yearly_flows
    @yearly_flows ||= stretches.map { |year| [ year.sum(&:contribution), year.sum(&:withdrawn) ] }
  end

  # With `accounts`, each year's RetirementPlan::AccountLedger::Record.
  def records
    @records ||= begin
      # With taxes, settling the tax takes the ledger through the years.
      taxed = stretches
      years.zip(taxed) { |year, months| ledger.pass(year, months) } unless @taxes
      ledger.records
    end
  end

  # The tax paid in a year, in today's money: nil when the plan's income is
  # already after tax.
  def taxes_in(year)
    taxed_flows.bills.fetch(year - first_year) * (1 / growth_to_year(year - first_year)) if @taxes
  end

  # The plan's years but one already begun: brackets are for a whole one.
  def whole_years
    (first_year_fraction == 1 ? first_year : first_year + 1)..last_year
  end

  # The key of the state a year is taxed in; nil without one.
  def tax_state_in(year)
    @taxes&.state_in(year)
  end

  # How one of its #whole_years comes to its tax, in today's money. Nil for
  # another, and as in #taxes_in.
  def tax_year(year)
    return if @taxes.nil? || !whole_years.cover?(year)

    income = taxed_flows.income_in(year)
    RetirementPlan::TaxYear.new(year: year, age: year - birth_year, state: tax_state_in(year), bill: taxes_in(year), income: income.total,
                                next_rate: @taxes.next_rate(year, income), returns: @taxes.filled(year, income)).in_money_of(growth_to_year(year - first_year).to_f)
  end

  # All the plan pays in tax, in today's money; nil as in #taxes_in.
  def lifetime_taxes
    rows.sum(BigDecimal("0")) { |row| taxes_in(row.year).total } if @taxes
  end

  # What its income adds to the price of health insurance over the plan, less
  # what it takes off, in today's money. Nil without such insurance.
  def lifetime_health
    rows.sum(BigDecimal("0")) { |row| taxes_in(row.year).health } if @health
  end

  # What accounts give over the plan, in today's money, by account id. The block
  # is given each year's RetirementPlan::AccountLedger::Record for its amounts.
  def lifetime_by_account
    records.each_with_object(Hash.new(BigDecimal("0"))) do |record, sums|
      yield(record).each { |id, amount| sums[id] += amount / inflation_to_end_of(record.year) }
    end
  end

  # And in penalties for taking money out early.
  def lifetime_penalties
    accounts ? records.sum(BigDecimal("0")) { |record| record.accounts.penalty / inflation_to_end_of(record.year) } : BigDecimal("0")
  end

  # All that came in and was looked at for tax, in today's money, and what had to
  # come out of pre-tax accounts. Both need accounts and tax.
  def lifetime_income
    records.sum(BigDecimal("0")) { |record| record.taxed_income.total.to_d / inflation_to_end_of(record.year) }
  end

  def lifetime_required
    records.sum(BigDecimal("0")) { |record| record.accounts.required.values.sum / inflation_to_end_of(record.year) }
  end

  # What Medicare adds for the plan's income, in today's money.
  def lifetime_surcharges
    rows.sum(BigDecimal("0")) { |row| taxes_in(row.year).surcharge } if @taxes
  end

  # What the accounts still hold at the end that was never taxed, in today's
  # money: `income` as it comes out, and `gain`. Nil without both accounts and
  # tax.
  def untaxed_at_end
    return unless accounts && @taxes

    records
    ledger.untaxed.transform_values { |amount| amount.to_d / inflation_to_end_of(last_year) }
  end

  # The same as each year ends, by year.
  def untaxed_by_year
    return unless accounts && @taxes

    records
    ledger.untaxed_by_year.to_h { |year, held| [ year, held.transform_values { |amount| amount.to_d / inflation_to_end_of(year) } ] }
  end

  # What a year's tax is on, in today's money: `taxable` after federal
  # deductions, and `total` all that came in. Needs accounts and tax.
  def taxed_in(year)
    income = records.fetch(year - first_year).taxed_income
    { taxable: @taxes.taxable(year, income), total: income.total }.transform_values { |amount| amount.to_d / inflation_to_end_of(year) }
  end

  # The part of each year's contribution that goes into a workplace plan.
  def workplace_savings
    @workplace_savings ||= stretches.map { |year| year.sum(&:workplace) }
  end

  def inflation_rate
    @inflation_rate
  end

  def current_assets
    @current_assets
  end

  def return_rate
    @return_rate
  end

  # What a whole year's spending lines come to, in today's money, without loan
  # repayments, which end when the loan does.
  def living_costs_in(year)
    costs = @streams.select { |stream| stream.kind.in?(%w[expense one_off]) && !stream.repayment && stream.active_in?(year, first_year) }
    costs.sum(BigDecimal("0")) { |stream| amount_in(stream, year) * stream.share_of(year) } / growth_to_year(year - first_year)
  end

  # What each line comes to over a whole year, in today's money, by its id. The
  # reference year counts whole too, so it reads as a yearly amount. A line that
  # starts or stops partway through a year counts for its part of it, and work
  # up to the retirement date.
  def line_amounts_in(year)
    @streams.select { |stream| stream.id && stream.active_in?(year, first_year) }.to_h do |stream|
      [ stream.id, amount_in(stream, year) * paid_part_of(year, stream) / growth_to_year(year - first_year) ]
    end
  end

  # What prices have grown by from the reference date to the end of a year, or
  # of a month of it.
  def inflation_to_end_of(year, month = 12)
    whole = (@inflation_to_end ||= {})[year] ||= inflation_factor(years_elapsed(year - first_year))
    return whole if month == 12

    # Costly to work out, and the same every year.
    whole * ((@inflation_after ||= {})[month] ||= (1 + @inflation_rate).power(BigDecimal(month - 12) / 12, 20))
  end

  # The savings at the end of a month, in today's money, with what the year has
  # set aside by then for spending still to come. Rounded, as a twelfth has no
  # exact decimal.
  def real_value_in(year, month)
    ends = (@month_ends ||= {})[year] ||= month_ends_of(year)
    (ends.fetch(month) / inflation_to_end_of(year, month)).round(10)
  end

  # Each month of the plan, counted as RetirementPlan::Timeline.month_at does,
  # with #real_value_in, worked out as they are read.
  def real_values
    from = RetirementPlan::Timeline.month_at(first_year, as_of.month)
    (from..RetirementPlan::Timeline.month_at(last_year, 12)).lazy.map { |at| [ at, real_value_in(*RetirementPlan::Timeline.date_of(at).values) ] }
  end

  # Takes something through a year's stretches month by month. The block is
  # given them, and a list to add what it has after each to. Returns that by
  # month, from the first the plan has. A retirement date inside a month can leave the parts
  # around it a month short, which then has what the one before it does.
  def by_month(year)
    months = stretches.fetch(year - first_year).flat_map(&:by_month)
    ended = []
    yield months, ended

    found = months.map(&:month).zip(ended).to_h
    found[12] = ended.last
    (months.first.month..12).each_with_object({}) { |month, all| all[month] = found.fetch(month) { all[month - 1] } }
  end

  # A year's row month by month, from the first the plan has. What the year has
  # set aside is in no account, so unlike #real_value_in this leaves it out.
  def months_in(year)
    parts = stretches.fetch(year - first_year).flat_map(&:by_month)
    passed = passed_through(year, parts)
    moved = parts.zip(numbers_of(parts), [ [ rows.fetch(year - first_year).start_value, 0, 0 ], *passed ].each_cons(2)).group_by(&:second)

    end_value = rows.fetch(year - first_year).start_value
    (parts.first.month..12).map do |month|
      contribution = withdrawal = growth = short = BigDecimal("0")
      moved.fetch(month, []).each do |part, _, (before, after)|
        fell_short, penalty = after[1] - before[1], after[2] - before[2]
        contribution += part.contribution
        withdrawal += part.withdrawn + penalty
        short += fell_short
        growth += after[0] - before[0] + part.withdrawn + penalty - fell_short - part.contribution
        end_value = after[0]
      end
      Month.new(year: year, month: month, contribution: contribution, withdrawal: withdrawal, growth: growth, end_value: end_value,
                end_value_real: end_value / inflation_to_end_of(year, month), short: short)
    end
  end

  # The part of the first year left from the reference date, that day
  # included: 1 from 1 January, a 31st of a twelfth from 31 December.
  def first_year_fraction
    @first_year_fraction ||= 1 - position_in_year(as_of)
  end

  # Before classification, existing expenses follow the plan rule. Only
  # recurring expenses can fund a cut, never a loan payment or a tax bill.
  def reduced_withdrawal(year, stretch, cut)
    draw = stretch.withdrawal.to_f
    return draw if cut.zero? || draw.zero? || year <= retirement_year

    span = Span.new(month: stretch.month, share: stretch.share, retired: true)
    available = amounts(year, "expense", span).sum do |stream, amount|
      stream.repayment ? 0.0 : amount.to_f * (stream.flexible_percent || 100) / 100
    end
    draw - [ draw * cut, available ].min
  end

  # Whether none of a year's row saves: every year from the retirement year
  # when retiring on 1 January, otherwise every year after it, and the
  # retirement year itself once the reference date is past the date.
  def retired_in?(year)
    return year >= retirement_year if retirement_on.nil?

    year > retirement_year || (year == retirement_year && retirement_shares.first.zero?)
  end

  # The portfolio on the retirement date, in today's money, before it pays
  # anything in retirement: nil when no day of the retirement year saves. What
  # the year has set aside for spending after the date counts as well.
  # Rounded, as a share of a year has no exact decimal.
  def value_at_retirement
    return if retirement_on.nil? || (share = retirement_shares.first).zero?

    n = retirement_year - first_year
    saving = stretches.fetch(n).first(spans_of(retirement_year).count { |span| !span.retired })
    value = if accounts
      record = records.fetch(n)
      accounts.pool.advance(record.opening, paid_in: record.paid_in, year: retirement_year, stretches: saving, allowance: record.allowance).total
    else
      saving.reduce(rows.fetch(n).start_value) { |held, stretch| stretch.through(held, growth_over(stretch.share)).closing }
    end
    ((value + saving.last.held) / ((n.zero? ? 1 : inflation_factor(years_elapsed(n - 1))) * (1 + @inflation_rate).power(share, 20))).round(10)
  end

  private
    # What a year holds after each of its parts, with what it fell short by and
    # paid in penalties until then.
    def passed_through(year, parts)
      n = year - first_year
      if accounts
        record = records.fetch(n)
        [].tap do |passed|
          accounts.pool.advance(record.opening, paid_in: record.paid_in, year: year, stretches: parts, allowance: record.allowance) { |balances, short, penalty| passed << [ balances.values.sum, short, penalty ] }
        end
      else
        value, short = rows.fetch(n).start_value, 0
        parts.map do |part|
          passed = part.through(value, growth_over(part.share))
          [ value = passed.closing.round(VALUE_PLACES), short += passed.short, 0 ]
        end
      end
    end

    # The month each part is: in turn when there is one for each month. A
    # retirement date inside a month can leave one more or one fewer.
    def numbers_of(parts)
      first = parts.first.month
      parts.size == 13 - first ? (first..12).to_a : parts.map(&:month)
    end

    def month_ends_of(year)
      n = year - first_year
      by_month(year) do |months, ended|
        if accounts
          record = records.fetch(n)
          left = months.each
          accounts.pool.advance(record.opening, paid_in: record.paid_in, year: year, stretches: months, allowance: record.allowance) { |balances| ended << balances.values.sum + left.next.held }
        else
          months.reduce(rows.fetch(n).start_value) do |value, month|
            month.through(value, growth_over(month.share)).closing.round(VALUE_PLACES).tap { |closing| ended << closing + month.held }
          end
        end
      end
    end

    def build_rows
      return build_account_rows if accounts

      value = @current_assets
      @depletion_year = nil

      stretches.each_with_index.map do |months, n|
        year = first_year + n
        contribution, withdrawal = yearly_flows[n]
        start_value = value
        short = 0
        months.each do |stretch|
          passed = stretch.through(value, growth_over(stretch.share))
          value = passed.closing.round(VALUE_PLACES)
          short += passed.short
        end
        @depletion_year ||= year if short.positive?

        Row.new(
          year: year, age: year - birth_year, start_value: start_value,
          contribution: contribution, withdrawal: withdrawal, growth: value - start_value + withdrawal - short - contribution,
          end_value: value, end_value_real: value / inflation_factor(years_elapsed(n))
        )
      end
    end

    def build_account_rows
      records.each_with_index.map do |record, n|
        passed = record.accounts
        @depletion_year ||= record.year if passed.shortfall.positive?

        Row.new(
          year: record.year, age: record.year - birth_year, start_value: record.opening.values.sum,
          contribution: record.contribution, withdrawal: record.withdrawal + passed.penalty,
          growth: passed.growth.values.sum - passed.fees.values.sum, end_value: passed.total, end_value_real: passed.total / inflation_factor(years_elapsed(n))
        )
      end
    end

    def ledger
      @ledger ||= RetirementPlan::AccountLedger.new(accounts, taxes: @taxes, health: @strategy_health)
    end

    # Each year before tax. Before retirement: the contribution, less manual
    # spending and plus manual income. From the retirement year: income less
    # spending.
    def years
      @years ||= (first_year..last_year).map do |year|
        n = year - first_year
        spans = spans_of(year)
        received = spans.map { |span| amounts(year, "income", span) }
        put_in = RetirementPlan::PaySavings.new(received, left: @limits&.in_year(year, share: part_of_year(n), prices: growth_to_year(n)))

        RetirementPlan::TaxedFlows::Year.new(
          year: year, share: part_of_year(n), growth: growth_over(part_of_year(n)),
          parts: spans.zip(put_in.spans, one_offs_in(year, spans)).map { |span, saved, one_offs|
            RetirementPlan::Stretch::Part.new(share: span.share, month: span.month, one_offs: one_offs, workplace: saved.flexible, fixed: saved.fixed,
                                              net: (span.retired ? net_income(year, span) : saving_net(year, n, span)) - saved.lost - saved.fixed.values.sum)
          },
          untaxed: put_in.untaxed, income: RetirementPlan::Taxes.income(put_in.taxed), coverage: (coverage_in(year, spans) if @health)
        )
      end
    end

    # Nil in a year whose income changes nothing about health insurance.
    def coverage_in(year, spans)
      paid = spans.map { |span| [ span, amounts(year, "expense", span).group_by { |stream, _| stream.coverage } ] }
      insured, medicare = %i[marketplace medicare].map { |kind| paid.sum(BigDecimal("0")) { |span, lines| lines.key?(kind) ? span.share : 0 } }
      ahead = @streams.any? { |stream| stream.coverage == :medicare && stream.active_in?(year + RetirementPlan::HealthCosts::LOOKBACK, first_year) }
      return if insured.zero? && medicare.zero? && !ahead

      premium = paid.sum(BigDecimal("0")) { |_, lines| lines.fetch(:marketplace, []).sum(BigDecimal("0")) { |_, amount| amount } }
      RetirementPlan::HealthCosts::Coverage.new(premium: premium, insured: insured, medicare: medicare, medicare_ahead: ahead)
    end

    # The spans of a year that nothing changes in: it is split at the retirement
    # date, where a stream starts, stops or is paid once, and where an account
    # opens.
    def spans_of(year)
      starts = year == first_year ? position_in_year(as_of) : 0
      parts = if year == retirement_year && @retirement_on
        retirement_shares.zip([ false, true ]).reject { |share, _| share.zero? }
      else
        [ [ part_of_year(year - first_year), year >= retirement_year ] ]
      end

      parts.flat_map do |share, retired|
        ends = starts + share
        cuts = changes_in(year).select { |cut| cut - starts > SAME_TIME && ends - cut > SAME_TIME }
        [ starts, *cuts, ends ].each_cons(2).map { |from, to| Span.new(share: to - from, retired: retired, month: (from * 12 + SAME_TIME).floor + 1) }.tap { starts = ends }
      end
    end

    # As shares of the year.
    def changes_in(year)
      months = @streams.select { |stream| stream.active_in?(year, first_year) }.flat_map { |stream| stream.changes_in(year) }
      months.concat(accounts.pool.openings_in(year)) if accounts
      months.uniq.sort.map { |month| BigDecimal(month - 1) / 12 }
    end

    # Income from transactions doesn't say where savings go, so a contribution
    # from it is split as the savings are.
    def taxed_flows
      @taxed_flows ||= begin
        savings = if accounts
          ledger
        else
          RetirementPlan::TaxedSavings.new(@savings_mix || RetirementPlan::TaxedSavings::Mix.new(taxable: @current_assets), alike: !@annual_contribution.zero? || @savings.present?)
        end
        RetirementPlan::TaxedFlows.new(years, taxes: @taxes, savings: savings, health: @health)
      end
    end

    # What one-offs come to in each of a year's spans, in the first for those
    # without a month. One whose month the first year has behind it has been
    # paid already.
    def one_offs_in(year, spans)
      payments = @streams.select { |stream| stream.one_off? && stream.active_in?(year, first_year) }
      placed = payments.group_by { |stream| stream.start_month ? spans.index { |span| span.month == stream.start_month } : 0 }
      spans.each_index.map do |n|
        placed.fetch(n, []).sum(BigDecimal("0")) { |stream| amount_in(stream, year) * (stream.kind == "one_off" ? -1 : 1) }
      end
    end

    def saving_net(year, n, span)
      contribution_for(n, span.share) + net_income(year, span, seeded: false)
    end

    # Below zero in a year whose pay does not cover its spending.
    def contribution_for(n, share)
      return @annual_contribution * growth_to_year(n) * share unless @savings

      pay_growth = growth_to_year(n, self.class.growth_against(@inflation_rate, @savings.pay_growth_rate))
      @savings.in_year(first_year + n, inflation: growth_to_year(n), pay_growth: pay_growth) * share
    end

    def net_income(year, span, **streams)
      total(year, "income", span, **streams) - total(year, "expense", span, **streams)
    end

    # The parts of the retirement year before the date and from it on, counted
    # from the reference date in the reference year. A reference date after the
    # retirement date leaves nothing to save.
    def retirement_shares
      starts = as_of.year == retirement_year ? position_in_year(as_of) : 0
      retires = [ position_in_year(@retirement_on), starts ].max
      [ retires - starts, 1 - retires ]
    end

    def position_in_year(date)
      self.class.year_position(date) - date.year
    end

    # A recurring stream's part of a span of the year. `seeded` keeps the seeded
    # streams or the manual ones only.
    def total(year, kind, span, **streams)
      amounts(year, kind, span, **streams).sum(BigDecimal("0")) { |_, amount| amount }
    end

    # Work stops on the retirement date, so none of it is paid in the `retired`
    # part of that year.
    def amounts(year, kind, span, seeded: nil)
      stopped = span.retired && year == retirement_year && @retirement_on.present?
      @streams
        .select { |stream| stream.kind == kind && stream.active_in?(year, first_year) && stream.covers?(year, span.month) && (seeded.nil? || stream.seeded == seeded) && !(stopped && stream.working) }
        .map { |stream| [ stream, amount_in(stream, year, span.month) * span.share ] }
    end

    # The part of a calendar year a stream is paid in.
    def paid_part_of(year, stream)
      return stream.share_of(year) unless stream.working && year == retirement_year && @retirement_on

      retired = 1 - BigDecimal(@retirement_on.yday - 1) / @retirement_on.end_of_year.yday
      [ stream.share_of(year) - retired, 0 ].max
    end

    # A year of it, at the rate of a month when it changes along the way.
    def amount_in(stream, year, month = nil)
      amount = stream.annual_amount
      amount *= stream.part_time.share_in(year, month) if stream.part_time
      return amount unless stream.indexed

      rate = stream.yearly_growth(@inflation_rate)
      amount * growth_to_reference_date(stream.valued_on, rate) * growth_to_year(year - first_year, rate)
    end

    # From the date a stream's amount is valued on to the reference date;
    # from there the stream grows as the contribution does.
    def growth_to_reference_date(valued_on, rate)
      return 1 if valued_on.nil? || valued_on == as_of

      @growth_to_reference_date ||= {}
      @growth_to_reference_date[[ valued_on, rate ]] ||= self.class.inflation_between(valued_on, as_of, rate)
    end

    # The contribution is today's money, so it grows from the reference date
    # to the start of row n, as end_value_real deflates from it: indexed by
    # calendar years instead, 31 December would save a year's inflation more
    # than 1 January did the next morning.
    def growth_to_year(n, rate = @inflation_rate)
      n.zero? ? 1 : inflation_factor(years_elapsed(n) - 1, rate)
    end

    def part_of_year(n)
      n.zero? ? first_year_fraction : 1
    end

    # Years from the reference date to the end of row n.
    def years_elapsed(n)
      first_year_fraction + n
    end

    def growth_over(share)
      (@growth_over ||= {})[share] ||= RetirementPlan::Stretch.part_of(1 + @return_rate, share)
    end

    # Whole years exactly; a fraction of a year (only ever f + n) through the
    # first year's inflation, computed once a rate, as BigDecimal#power is
    # costly and the solver runs a simulation per candidate year.
    def inflation_factor(years, rate = @inflation_rate)
      whole = years.floor
      factor = (1 + rate)**whole
      years == whole ? factor : factor * first_year_inflation(rate)
    end

    def first_year_inflation(rate)
      @first_year_inflation ||= {}
      @first_year_inflation[rate] ||= fractional_power(1 + rate)
    end

    # BigDecimal#** takes only whole exponents exactly; the first year's
    # fraction needs #power with a precision.
    def fractional_power(base)
      first_year_fraction == 1 ? base : base.power(first_year_fraction, 20)
    end
end
