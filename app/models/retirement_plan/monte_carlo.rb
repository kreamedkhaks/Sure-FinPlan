# Monte Carlo for the year-by-year planner.
#
# Pure, like RetirementPlan::Simulation: every input is handed in, the seed
# among them, and nothing here reads the clock, the database or the current
# request.
#
# Each year's return is drawn from a log-normal whose median is the plan's
# expected return:
#
#   1 + r_t = (1 + r) * exp(sigma * z_t),  z_t ~ N(0, 1)
#
# so with sigma = 0 every path is the deterministic projection, and a return
# can never fall below -100%. The first year is only the part of it left
# from the reference date, as in the Simulation, so its draw covers that
# fraction f of a year: (1 + r)^f * exp(sigma * sqrt(f) * z), the log-normal
# over f years. A year's return is spread evenly over its months, as the
# Simulation's is. A path whose withdrawal the portfolio cannot meet has run
# out and counts as a failure.
#
# What goes in and comes out each month does not depend on returns, so they
# come from RetirementPlan::Simulation once per retirement year and are
# replayed here in Float, which is what makes thousands of paths affordable.
# Milestones that wait on money are settled there too, on the expected return,
# so every path starts and ends what is tied to them in the same years.
# A plan with settings of its own for its accounts is replayed account by
# account, each around its own rate, by RetirementPlan::AccountReplay. That
# takes many times longer, so fewer paths answer for it.
#
# The normals are drawn once per run and shared by every question asked of
# it: the success rate, the confident year, and every heatmap cell (common
# random numbers), so answers differ only by their inputs.
#
# A run goes on after the page that asked for it is closed. Ruby lets a busy
# thread keep its turn for up to 100 milliseconds, and a page waits for one at
# each of its queries, so a run offers its turn before every path.
class RetirementPlan::MonteCarlo
  PERCENTILES = [ 10, 25, 50, 75, 90 ].freeze
  RETURN_STEPS = [ -0.02, -0.01, 0, 0.01, 0.02 ].freeze
  SAVINGS_STEPS = [ -0.10, -0.05, 0, 0.05, 0.10 ].freeze

  ACCOUNT_PATHS = 2_000
  # Half a cent of slack for the Float replay: an exact-to-the-cent plan the
  # Simulation meets must not fail here on rounding.
  SLACK = 0.005

  def self.paths_for(paths, accounts:)
    accounts ? [ paths, ACCOUNT_PATHS ].min : paths
  end

  # Standard normals by the Box-Muller transform, two per pair of uniforms.
  def self.normals(rng, count)
    Array.new((count + 1) / 2) do
      u1 = 1.0 - rng.rand # (0, 1], so the log is finite
      u2 = rng.rand
      radius = Math.sqrt(-2.0 * Math.log(u1))
      [ radius * Math.cos(2 * Math::PI * u2), radius * Math.sin(2 * Math::PI * u2) ]
    end.flatten.first(count)
  end

  # Nearest-rank percentile: the smallest value with at least p% of the
  # values at or below it.
  def self.percentile(values, p)
    sorted = values.sort
    sorted[[ (p / 100.0 * sorted.size).ceil - 1, 0 ].max]
  end

  attr_reader :retirement_year, :volatility, :seed, :paths, :savings_rate

  def expected_annual_return
    @inputs.fetch(:expected_annual_return).to_d
  end

  # `retirement_on` splits the run's own retirement year at that date, as in
  # the Simulation. A run asked about another year, as the confident-year
  # search is, retires on 1 January of it.
  #
  # With `own_income` the plan's lines hold its income and spending, so there
  # is no contribution: `annual_income` and `savings_rate` are this year's, and
  # another savings rate puts that much more, or less, away each year.
  def initialize(simulation_inputs:, retirement_year:, annual_income:, savings_rate:, volatility:, seed:, paths:, withdrawal_cut: 0, retirement_on: nil, own_income: false)
    @inputs = simulation_inputs
    @retirement_year = retirement_year
    @retirement_on = retirement_on
    @annual_income = annual_income.to_d
    @own_income = own_income
    @savings_rate = savings_rate.to_d
    @volatility = volatility
    @withdrawal_cut = withdrawal_cut.to_f
    @sigma = volatility.to_f
    @seed = seed
    @paths = self.class.paths_for(paths, accounts: simulation_inputs[:accounts])
  end

  def success_rate(retirement_year: nil)
    run(simulation(retirement_year: retirement_year))[:success_rate]
  end

  # The portfolio at the end of each year, in today's money, at each
  # percentile across the paths.
  def percentiles
    @percentiles ||= begin
      values = run(simulation, keep_values: true)[:values]
      fraction = base_simulation.first_year_fraction.to_f
      deflators = (0...year_count).map { |t| (1 + base_simulation.inflation_rate.to_f)**(fraction + t) }

      PERCENTILES.to_h do |p|
        [ p, (0...year_count).map { |t| self.class.percentile(values.map { |path| path[t] }, p) / deflators[t] } ]
      end
    end
  end

  # The same draws with each path's retirement-year returns reordered worst
  # first: the same average return, the worst sequence. Worst first is not
  # always worse when income tops spending in a retired year, so a path
  # passes only if it lasts in its own order as well.
  def stress_success_rate
    run(simulation, worst_first: true)[:success_rate]
  end

  # The first year whose success rate reaches `target`, or nil if none does
  # by the last year with spending.
  #
  # Costly: a full run of every path for each candidate year, with no early
  # exit, because lasting is not monotonic in the year (a later start
  # can fail where an earlier one lasts). Keep it out of a page's own render,
  # such as in a lazy frame, and cache the answer.
  #
  # No year after the last one with spending is tried: a retirement with
  # nothing to fund would last on every path.
  def confident_year(target)
    target = target.to_f
    last_try = RetirementPlan::Timeline.last_spending_year(@inputs.fetch(:streams), last_year, first_year: first_year, milestones: @inputs.fetch(:milestones, []))
    return nil if last_try.nil?

    (first_year..last_try).detect { |year| success_rate(retirement_year: year) >= target }
  end

  # 5 x 5: rows step the expected return, columns the savings rate, both
  # ascending, each cell on the same draws.
  def heatmap
    RETURN_STEPS.map do |return_step|
      SAVINGS_STEPS.map do |savings_step|
        rate = (@savings_rate + savings_step.to_d).clamp(0, 1)
        sim = simulation(
          expected_annual_return: @inputs.fetch(:expected_annual_return).to_d + return_step.to_d,
          accounts: @inputs[:accounts]&.with_return_step(return_step.to_d), account_detail: @inputs[:account_detail]&.with_return_step(return_step.to_d),
          annual_contribution: @annual_income * (@own_income ? rate - @savings_rate : rate), savings: savings_at(rate)
        )
        { return_step: return_step, savings_step: savings_step, success_rate: run(sim)[:success_rate] }
      end
    end
  end

  private
    # The plan's own rate keeps its own savings, so that column is the plan.
    def savings_at(rate)
      savings = @inputs[:savings]
      savings.nil? || rate == @savings_rate ? savings : savings.at_rate(rate)
    end

    def base_simulation
      @base_simulation ||= simulation
    end

    def simulation(retirement_year: nil, **overrides)
      dated = retirement_year.nil? ? { retirement_year: @retirement_year, retirement_on: @retirement_on } : { retirement_year: retirement_year }
      RetirementPlan::Timeline.simulate(**@inputs.merge(overrides), **dated)
    end

    def first_year
      @inputs.fetch(:as_of).year
    end

    def last_year
      @inputs.fetch(:birth_year) + @inputs.fetch(:end_age)
    end

    def year_count
      last_year - first_year + 1
    end

    # One row of normals per path, drawn once from the seed.
    def draws
      @draws ||= begin
        flat = self.class.normals(Random.new(@seed), @paths * year_count)
        flat.each_slice(year_count).to_a
      end
    end

    def run(sim, keep_values: false, worst_first: false)
      return run_accounts(sim, keep_values:, worst_first:) if sim.accounts

      years = years_of(sim)
      sorted_from = worst_first_from(sim)
      survived = 0
      values = [] if keep_values

      markets.each_with_index do |(market, monthly), path|
        Thread.pass
        lasted, path_values = replay(sim.current_assets.to_f, years, market, monthly, keep_values:)
        lasted &&= replay(sim.current_assets.to_f, years, *worst_first_market(path, sorted_from)).first if worst_first

        survived += 1 if lasted
        values << path_values if keep_values
      end

      { success_rate: survived.fdiv(@paths), values: values }
    end

    # A part-year first year draws a fraction of a year's shock, so the
    # worst-first order starts at the first whole year: placed in the part
    # year, the worst draw would barely move the path. Retired before the
    # reference year, every modelled year is retired.
    def worst_first_from(sim)
      split = (sim.retirement_year - first_year).clamp(0, year_count)
      sim.first_year_fraction < 1 ? [ split, 1 ].max.clamp(0, year_count) : split
    end

    # What the markets did to each year on top of the expected rate, and to a
    # month of it, depends on the draws alone, so it is worked out once for
    # every question.
    def markets
      @markets ||= draws.map { |z| market_of(z) }
    end

    # Sorting the draws, not the factors, keeps the first year's factor a
    # fraction of a year's.
    def worst_first_market(path, sorted_from)
      z = draws[path]
      market_of(z[0...sorted_from] + z[sorted_from..].sort)
    end

    def market_of(z)
      fraction = base_simulation.first_year_fraction.to_f
      shocks = z.each_with_index.map { |zt, t| t.zero? ? @sigma * Math.sqrt(fraction) * zt : @sigma * zt }
      # The months of a row that is one stretch; #replay works out the others.
      first_months = RetirementPlan::Stretch.new(share: base_simulation.first_year_fraction).months
      [ shocks.map { |shock| Math.exp(shock) }, shocks.each_with_index.map { |shock, t| Math.exp(shock / (t.zero? ? first_months : RetirementPlan::Stretch::MONTHS)) } ]
    end

    def run_accounts(sim, keep_values:, worst_first:)
      replay = RetirementPlan::AccountReplay.new(sim, withdrawal_cut: @withdrawal_cut)
      sorted_from = worst_first_from(sim)
      survived = 0
      values = [] if keep_values

      markets.each_with_index do |(market, monthly), path|
        Thread.pass
        lasted, path_values = replay.call(market, monthly, keep_values:)
        lasted &&= replay.call(*worst_first_market(path, sorted_from)).first if worst_first

        survived += 1 if lasted
        values << path_values if keep_values
      end

      { success_rate: survived.fdiv(@paths), values: values }
    end

    # Each year's stretches as #replay reads them: how many months, what comes
    # out and goes in each month, what does once, what the expected return grows
    # it by over the stretch and over a month, and the part it is of its row.
    def years_of(sim)
      # A return of -100% or worse leaves nothing: the heatmap's lower steps
      # can take a valid return past it, and a negative factor would flip
      # the portfolio's sign rather than empty it.
      base = [ 1 + sim.return_rate.to_f, 0.0 ].max
      sim.stretches.each_with_index.map do |stretches, index|
        whole = stretches.sum(&:share).to_f
        # The market multiplier that would leave this year's opening capital flat.
        threshold = 1.0 / (base**whole) if @withdrawal_cut.positive? && sim.first_year + index >= sim.retirement_year
        months = stretches.map do |stretch|
          count = stretch.months
          growth = base**stretch.share.to_f
          reduced = sim.reduced_withdrawal(sim.first_year + index, stretch, @withdrawal_cut) / count
          [ count, stretch.withdrawal.to_f / count, (stretch.savings + stretch.workplace).to_f / count, stretch.received.to_f - stretch.one_off.to_f,
            growth, growth**(1.0 / count), stretch.share.to_f / whole, reduced ]
        end
        [ months, threshold ]
      end
    end

    # Whether one path lasts, and, when kept, its value at the end of each
    # year.
    def replay(value, years, market, monthly_market, keep_values: false)
      lasted = true
      path_values = [] if keep_values

      lost = false
      years.each_with_index do |(stretches, threshold), t|
        stretches.each do |count, withdrawn, saved, at_once, growth, monthly, part, reduced|
          withdrawn = reduced if lost
          if part == 1
            growth *= market[t]
            monthly *= monthly_market[t]
          else
            moved = market[t]**part
            growth *= moved
            monthly *= moved**(1.0 / count)
          end
          value += at_once
          met = value >= -SLACK
          value = 0.0 if value < 0
          grown = monthly - 1
          # What an amount put in as each month ends comes to; one taken out as
          # each starts has a month more.
          evenly = grown.abs < 1e-9 ? count : (growth - 1) / grown
          value = value * growth + (saved - withdrawn * monthly) * evenly
          if !met || value < -SLACK
            lasted = false
            value = 0.0 if value < 0
          end
        end
        lost = threshold && market[t] < threshold - 1e-12
        path_values << value if keep_values
      end

      [ lasted, path_values ]
    end
end
