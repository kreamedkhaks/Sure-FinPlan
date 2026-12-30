# The retirement planner's year-by-year projection.
#
# Pure, like RetirementPlan::Projection: every input is handed in, the
# reference date among them, and nothing here reads the clock, the database or
# the current request.
#
# One row per calendar year, from the reference date's year to the year the
# plan's owner reaches the end age. Within a year the withdrawal comes out
# first and the contribution goes in last:
#
#   V(n + 1) = (V(n) - W(n)) * (1 + r) + C(n)
#
# The first year counts only the part of it left from the reference date,
# the date itself included: its growth compounds over that fraction of a year,
# and its contribution and recurring flows are that fraction of a year's. A
# one-off is a single payment and comes out whole. Without this, a plan read
# on 31 December would count a whole year that has a day left.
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
# when given. The retirement-year row is then split at that date: the days
# before it save, as a saving year does, and the days from it on are retired,
# each part its share of the year's days (counted from the reference date in
# the reference year), and the row's flows are the two parts' sum.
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
# paid.
class RetirementPlan::Simulation
  # A calendar-year span of spending or income. `start_year` nil runs from the
  # reference year; `end_year` nil runs to the end age. A one-off, paid or
  # received, falls in its start year, and with `every_years` again each time
  # that many years have passed, up to its end year. `seeded` marks a stream
  # seeded from today's spending and loans, which the contribution already
  # pays for until retirement, and `repayment` one that pays off a loan.
  #
  # `start_link` and `end_link` tie an end to a milestone, as [ id, edge,
  # offset in years ]. RetirementPlan::Timeline puts years in their place
  # before a simulation reads the stream.
  #
  # `workplace_share` is the part of an income that goes into a workplace plan.
  #
  # `part_time` is a stretch of years on a share of the amount, and `working`
  # marks income that stops the day its owner retires: of a retirement year
  # split at a date, it is paid for the days before it. `treatment` says how
  # income is taxed when its amount is before tax. `id` is the plan's line it
  # comes from.
  Stream = Data.define(:kind, :annual_amount, :start_year, :end_year, :indexed, :valued_on, :seeded, :growth_rate, :every_years, :repayment, :start_link, :end_link, :part_time, :working, :treatment, :workplace_share, :id) do
    def initialize(kind:, annual_amount:, start_year: nil, end_year: nil, indexed: true, valued_on: nil, seeded: false, growth_rate: 0, every_years: nil,
                   repayment: false, start_link: nil, end_link: nil, part_time: nil, working: false, treatment: nil, workplace_share: 0, id: nil)
      super(kind: kind.to_s, annual_amount: annual_amount.to_d, start_year:, end_year:, indexed:, valued_on:, seeded:, growth_rate: growth_rate.to_d, every_years:,
            repayment:, start_link:, end_link:, part_time:, working:, treatment:, workplace_share:, id:)
    end

    def linked?
      start_link.present? || end_link.present?
    end

    def one_off?
      kind.in?(%w[one_off one_off_income])
    end

    def active_in?(year, first_year)
      from = start_year || (first_year if one_off?)
      return false if (from && year < from) || (end_year && year > end_year)
      return true unless one_off?

      every_years ? ((year - from) % every_years).zero? : year == from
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

  # Inflation from one date to another, counting each year's days against
  # that year's length, as #first_year_fraction does, so that 31 December
  # to 1 January is a day either way.
  def self.inflation_between(from, to, inflation_rate)
    years = year_position(to) - year_position(from)
    years.frac.zero? ? (1 + inflation_rate)**years.to_i : (1 + inflation_rate).power(years, 20)
  end

  def self.year_position(date)
    date.year + BigDecimal(date.yday - 1) / date.end_of_year.yday
  end

  Row = Data.define(:year, :age, :start_value, :contribution, :withdrawal, :growth, :end_value, :end_value_real)

  attr_reader :as_of, :retirement_year, :retirement_on, :birth_year, :end_age
  # When each milestone happens, by id: RetirementPlan::Timeline::Moment. One
  # that never does is not in it.
  attr_reader :moments
  attr_reader :accounts

  # `paid_in` is what was paid into each layered account, as the pool takes it.
  Accounts = Data.define(:pool, :balances, :paid_in) do
    def initialize(pool:, balances:, paid_in: {})
      super
    end

    def with_return_step(step)
      with(pool: pool.with_return_step(step))
    end
  end

  def initialize(as_of:, current_assets:, annual_contribution:, expected_annual_return:, inflation_rate:, streams:, retirement_year:, birth_year:, end_age:, retirement_on: nil, savings: nil, moments: {}, accounts: nil, taxes: nil, savings_mix: nil)
    @as_of = as_of.to_date
    @current_assets = current_assets.to_d
    @annual_contribution = annual_contribution.to_d
    @savings = savings
    @moments = moments
    @accounts = accounts
    @taxes = taxes
    @savings_mix = savings_mix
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

  # Each year's [contribution, withdrawal]. RetirementPlan::MonteCarlo replays
  # them under varying returns; with `taxes` they carry the tax of the expected
  # path.
  def yearly_flows
    @yearly_flows ||= if accounts
      records.map { |record| [ record.contribution, record.withdrawal ] }
    else
      @taxes ? taxed_flows.flows : years_before_tax.map { |_, net, one_offs| flows_before_tax(net, one_offs) }
    end
  end

  # With `accounts`, each year's RetirementPlan::AccountLedger::Record.
  def records
    @records ||= begin
      if @taxes
        taxed_flows.flows
      else
        years_before_tax.each do |year, net, one_offs|
          contribution, withdrawal = flows_before_tax(net, one_offs)
          ledger.pass(flows_year(year, net, one_offs, part_of_year(year - first_year)), withdrawal: withdrawal, contribution: contribution)
        end
      end
      ledger.records
    end
  end

  # The tax paid in a year, in today's money: nil when the plan's income is
  # already after tax.
  def taxes_in(year)
    taxed_flows.bills.fetch(year - first_year) * (1 / growth_to_year(year - first_year)) if @taxes
  end

  # What a year puts away and takes out: [ contribution, withdrawal for
  # recurring spending, withdrawal for one-offs ]. One-off income pays for the
  # year's one-offs first and then its spending; a one-off it does not cover
  # comes out of the portfolio, not out of the year's saving.
  def self.split(net, one_offs)
    net += [ one_offs, 0 ].max
    [ [ net, 0 ].max, [ -net, 0 ].max, [ -one_offs, 0 ].max ]
  end

  # The part of each year's contribution that goes into a workplace plan. When
  # a year saves less than its pay puts in there, all it saves does.
  def workplace_savings
    @workplace_savings ||= if accounts
      records.map(&:workplace)
    else
      yearly_flows.each_with_index.map { |(contribution, _), n| [ workplace_pay(first_year + n, part_of_year(n)), contribution ].min }
    end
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
    costs.sum(BigDecimal("0")) { |stream| amount_in(stream, year) } / growth_to_year(year - first_year)
  end

  # What each line comes to over a whole year, in today's money, by its id. The
  # reference year counts whole too, so it reads as a yearly amount. Work that
  # stops partway through a year is paid up to that day.
  def line_amounts_in(year)
    @streams.select { |stream| stream.id && stream.active_in?(year, first_year) }.to_h do |stream|
      [ stream.id, amount_in(stream, year) * (stream.working ? worked_part_of(year) : 1) / growth_to_year(year - first_year) ]
    end
  end

  # What prices have grown by from the reference date to a year's end.
  def inflation_to_end_of(year)
    inflation_factor(years_elapsed(year - first_year))
  end

  # The part of the first year left from the reference date, that day
  # included: 1 from 1 January, 1/365 from 31 December.
  def first_year_fraction
    @first_year_fraction ||= BigDecimal((as_of.end_of_year - as_of).to_i + 1) / as_of.end_of_year.yday
  end

  # Whether none of a year's row saves: every year from the retirement year
  # when retiring on 1 January, otherwise every year after it, and the
  # retirement year itself once the reference date is past the date.
  def retired_in?(year)
    return year >= retirement_year if retirement_on.nil?

    year > retirement_year || (year == retirement_year && retirement_shares.first.zero?)
  end

  # The portfolio on the retirement date, in today's money, before it pays
  # anything in retirement: nil when no day of the retirement year saves.
  # A year's one-offs have no date: what they cost comes out first, as it does
  # in its row, and what they bring in comes last, so it is not in yet.
  # Rounded, as a share of a year has no exact decimal.
  def value_at_retirement
    return if retirement_on.nil? || (share = retirement_shares.first).zero?

    n = retirement_year - first_year
    net = saving_net(retirement_year, n, share) - tax_before_retirement(share)
    spent = [ -net, 0 ].max + [ -net_one_offs(retirement_year), 0 ].max
    value = if accounts
      record = records.fetch(n)
      accounts.pool.advance(record.opening, paid_in: record.paid_in, year: retirement_year, withdrawal: spent, savings: [ net, 0 ].max, fraction: share).total
    else
      [ rows.fetch(n).start_value - spent, 0 ].max * (1 + @return_rate).power(share, 20) + [ net, 0 ].max
    end
    (value / ((n.zero? ? 1 : inflation_factor(years_elapsed(n - 1))) * (1 + @inflation_rate).power(share, 20))).round(10)
  end

  private
    def build_rows
      return build_account_rows if accounts

      value = @current_assets
      @depletion_year = nil

      (first_year..last_year).map do |year|
        n = year - first_year
        contribution, withdrawal = yearly_flows[n]
        start_value = value

        if @depletion_year.nil? && withdrawal > value
          @depletion_year = year
        end

        after_withdrawal = [ value - withdrawal, 0 ].max
        growth = after_withdrawal * (growth_factor(n) - 1)
        value = after_withdrawal + growth + contribution

        Row.new(
          year: year, age: year - birth_year, start_value: start_value,
          contribution: contribution, withdrawal: withdrawal, growth: growth,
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
      @ledger ||= RetirementPlan::AccountLedger.new(accounts)
    end

    def flows_before_tax(net, one_offs)
      contribution, recurring, one_off = self.class.split(net, one_offs)
      [ contribution, recurring + one_off ]
    end

    # Before retirement: the contribution, less manual spending and plus
    # manual income, goes in; what it cannot cover comes out, with one-offs.
    # From the retirement year: spending less income comes out, and income
    # beyond spending goes back in. A retirement year split at a date nets
    # its saving and retired parts.
    def years_before_tax
      (first_year..last_year).map do |year|
        n = year - first_year
        net = if year == retirement_year && @retirement_on
          # A manual stream runs through both parts, so it is counted once over
          # the year: its two shares can add up to a hair over the whole.
          saving_share, retired_share = retirement_shares
          contribution_for(n, saving_share) + net_income(year, part_of_year(n), seeded: false) + net_income(year, retired_share, seeded: true)
        elsif year < retirement_year
          saving_net(year, n, part_of_year(n))
        else
          net_income(year, part_of_year(n))
        end
        [ year, net, net_one_offs(year) ]
      end
    end

    # Income from transactions doesn't say where savings go, so a contribution
    # from it is split as the savings are.
    def taxed_flows
      @taxed_flows ||= begin
        years = years_before_tax.map { |year, net, one_offs| flows_year(year, net, one_offs, part_of_year(year - first_year)) }
        savings = if accounts
          ledger
        else
          RetirementPlan::TaxedSavings.new(@savings_mix || RetirementPlan::TaxedSavings::Mix.new(taxable: @current_assets), alike: !@annual_contribution.zero? || @savings.present?)
        end
        RetirementPlan::TaxedFlows.new(years, taxes: @taxes, savings: savings)
      end
    end

    def flows_year(year, net, one_offs, share)
      received = amounts(year, "income", share).select { |stream, _| stream.treatment }.map { |stream, amount| [ stream.treatment, amount ] }
      untaxed = received.sum(BigDecimal("0")) { |treatment, amount| amount * (1 - treatment.counted_share + treatment.untaxed_share) }
      RetirementPlan::TaxedFlows::Year.new(year:, net:, one_offs:, share:, untaxed:, workplace: workplace_pay(year, share), income: RetirementPlan::Taxes.income(received), growth: growth_factor(year - first_year))
    end

    # What pay puts into a workplace plan in a year.
    def workplace_pay(year, share)
      amounts(year, "income", share).sum(BigDecimal("0")) { |stream, amount| amount * stream.workplace_share }
    end

    # The tax on the part of the retirement year's income that comes before the
    # date.
    def tax_before_retirement(share)
      return 0 unless @taxes

      whole, before = [ part_of_year(retirement_year - first_year), share ].map { |part| flows_year(retirement_year, 0, 0, part) }
      total = whole.income.total
      total.zero? ? 0 : taxed_flows.bill_on_income(whole).total * (before.income.total / total).to_d(10)
    end

    def net_one_offs(year)
      total(year, "one_off_income", 1) - total(year, "one_off", 1)
    end

    def saving_net(year, n, share)
      contribution_for(n, share) + net_income(year, share, seeded: false)
    end

    # Below zero in a year whose pay does not cover its spending.
    def contribution_for(n, share)
      return @annual_contribution * growth_to_year(n) * share unless @savings

      pay_growth = growth_to_year(n, self.class.growth_against(@inflation_rate, @savings.pay_growth_rate))
      @savings.in_year(first_year + n, inflation: growth_to_year(n), pay_growth: pay_growth) * share
    end

    def net_income(year, share, **streams)
      total(year, "income", share, **streams) - total(year, "expense", share, **streams)
    end

    # The retirement year's saving days, before the date, and retired days,
    # from it, each over that year's own length. In the reference year both
    # count from the reference date, so together they make the first row's
    # fraction; a reference date after the retirement date leaves no saving
    # days.
    def retirement_shares
      year_end = @retirement_on.end_of_year
      counted_from = [ @retirement_on.beginning_of_year, as_of ].max
      saving_days = [ (@retirement_on - counted_from).to_i, 0 ].max
      retired_days = (year_end - [ @retirement_on, counted_from ].max).to_i + 1

      [ saving_days, retired_days ].map { |days| BigDecimal(days) / year_end.yday }
    end

    # A one-off is paid whole; a recurring stream only for its `share` of the
    # year: the part of the first year left, or a part of a split retirement
    # year. `seeded` keeps the seeded streams or the manual ones only.
    def total(year, kind, share, seeded: nil)
      amounts(year, kind, share, seeded: seeded).sum(BigDecimal("0")) { |_, amount| amount }
    end

    def amounts(year, kind, share, seeded: nil)
      @streams
        .select { |stream| stream.kind == kind && stream.active_in?(year, first_year) && (seeded.nil? || stream.seeded == seeded) }
        .map { |stream| [ stream, amount_in(stream, year) * (stream.working ? working_share(year, share) : share) ] }
    end

    def working_share(year, share)
      year == retirement_year && @retirement_on ? retirement_shares.first : share
    end

    # The part of a calendar year before retirement.
    def worked_part_of(year)
      return 1 unless year == retirement_year && @retirement_on

      BigDecimal(@retirement_on.yday - 1) / @retirement_on.end_of_year.yday
    end

    def amount_in(stream, year)
      amount = stream.annual_amount
      amount *= stream.part_time.share_in(year) if stream.part_time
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

    def growth_factor(n)
      n.zero? ? first_year_growth : 1 + @return_rate
    end

    # Whole years exactly; a fraction of a year (only ever f + n) through the
    # first year's inflation, computed once a rate, as BigDecimal#power is
    # costly and the solver runs a simulation per candidate year.
    def inflation_factor(years, rate = @inflation_rate)
      whole = years.floor
      factor = (1 + rate)**whole
      years == whole ? factor : factor * first_year_inflation(rate)
    end

    def first_year_growth
      @first_year_growth ||= fractional_power(1 + @return_rate)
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
