require "test_helper"

# 100,000 today and 10,000 saved a year, with no return and no inflation, so
# the savings end 2026 at 110,000, 2027 at 120,000 and so on.
class RetirementPlan::TimelineTest < ActiveSupport::TestCase
  AS_OF = Date.new(2026, 1, 1)
  Stream = RetirementPlan::Simulation::Stream
  Criterion = RetirementPlan::Timeline::Criterion
  Milestone = RetirementPlan::Timeline::Milestone

  test "a date is reached as its month starts, and one already past is reached already" do
    moments = simulate(year("house", 2030), year("past", 2020), year("move", 2030, 5)).moments

    assert_equal [ 2030, 1, at(2030), false ], moments["house"].to_h.values
    assert_equal [ 2030, 5, at(2030, 5), false ], moments["move"].to_h.values
    assert_equal [ 2020, 1, at(2020), true ], moments["past"].to_h.values
    assert_equal [ 2030, 2031 ], moments.values_at("house", "move").map(&:next_year)
    assert_equal 2050, moments["retirement"].year
  end

  test "a date past the end of the plan is never reached" do
    assert_nil simulate(year("late", 2100)).moments["late"]
  end

  test "an amount is judged at a month's end, and what starts with it starts the next month" do
    sim = simulate(metric("rich", "reaches", 130_000), streams: [ spending(1_000, start_link: [ "rich", "from", 0 ]) ])

    assert_equal [ 2028, 12, at(2029), false ], sim.moments["rich"].to_h.values
    assert_equal [ 10_000, 10_000, 10_000, 9_000 ], sim.rows.first(4).map(&:contribution)

    # A twelfth of 10,000 a month passes 115,000 with the sixth of 2027.
    sim = simulate(metric("rich", "reaches", 115_000), streams: [ spending(1_200, start_link: [ "rich", "from", 0 ]) ])
    assert_equal [ 2027, 6, at(2027, 7), false ], sim.moments["rich"].to_h.values
    assert_equal [ 10_000, 9_400, 8_800 ], sim.rows.first(3).map { |row| row.contribution.round(6) }
  end

  test "retirement comes in its month, and what is tied to it starts and stops then" do
    streams = [ Stream.new(kind: "expense", annual_amount: 1_200, end_link: [ "retirement", "until", 0 ]), spending(12_000, start_link: [ "retirement", "from", 0 ]) ]
    sim = simulate(streams: streams, retirement_year: 2030, retirement_on: Date.new(2030, 7, 1), annual_contribution: 0)

    assert_equal [ 2030, 7 ], sim.moments["retirement"].then { [ _1.year, _1.month ] }
    assert_equal [ 6_600, 12_000 ], [ 2030, 2031 ].map { |year| sim.yearly_flows[year - 2026].last.round(6) }
  end

  test "a plan that starts partway through a year has the rest of it to reach an amount" do
    moments = simulate(year("spring", 2026, 3), metric("rich", "reaches", 102_500), as_of: Date.new(2026, 10, 1)).moments

    assert moments["spring"].reached_already
    assert_equal [ 2026, 12 ], moments["rich"].then { [ _1.year, _1.month ] }
  end

  test "a one-off tied to an amount is paid in the month after it is met" do
    sim = simulate(metric("rich", "reaches", 115_000), streams: [ Stream.new(kind: "one_off", annual_amount: 9_000, start_link: [ "rich", "from", 0 ]) ])

    assert_equal [ 115_000, 106_833.33 ], [ 6, 7 ].map { |month| sim.real_value_in(2027, month).round(2) }
  end

  test "an amount met today is reached already" do
    assert_equal [ 2026, 1, at(2026), true ], simulate(metric("now", "reaches", 100_000)).moments["now"].to_h.values
  end

  test "once reached, a milestone stays reached though its own spending undoes it" do
    sim = simulate(metric("rich", "reaches", 130_000), streams: [ spending(50_000, start_link: [ "rich", "from", 0 ]) ])

    assert_equal 2028, sim.moments["rich"].year
    assert_equal 90_000, sim.rows[3].end_value
  end

  test "each milestone is settled on the money the ones before it leave" do
    sim = simulate(metric("later", "reaches", 150_000), metric("first", "reaches", 120_000),
                   streams: [ spending(5_000, start_link: [ "first", "from", 0 ]) ])

    # 120,000 at the end of 2027, then 5,000 a year.
    assert_equal [ 2027, 2033 ], sim.moments.values_at("first", "later").map(&:year)
  end

  test "operators, against today's money, the year's own money and a multiple of living costs" do
    assert_equal 2027, simulate(metric("m", "exceeds", 110_000)).moments["m"].year
    assert simulate(metric("m", "falls_to", 100_000)).moments["m"].reached_already
    assert_nil simulate(metric("m", "falls_below", 100_000)).moments["m"]

    inflated = { inflation_rate: BigDecimal("0.1") }
    # 110,000 and 121,000 in the money of 2026 and 2027.
    assert_equal 2026, simulate(metric("m", "reaches", 110_000, target: "future"), **inflated).moments["m"].year
    assert_equal 2050, simulate(metric("m", "reaches", 110_000), **inflated, retirement_year: 2050).moments["m"]&.year || 2050

    costs = [ spending(6_000, seeded: true) ]
    assert_equal 2030, simulate(metric("m", "reaches", 25, target: "multiple"), streams: costs).moments["m"].year
    assert_nil simulate(metric("m", "reaches", 25, target: "multiple")).moments["m"]
  end

  test "loan repayments are no part of the living costs a multiple is taken of" do
    costs = [ spending(6_000, seeded: true), spending(90_000, seeded: true, repayment: true) ]

    assert_equal 2030, simulate(metric("m", "reaches", 25, target: "multiple"), streams: costs).moments["m"].year
  end

  test "net worth and debt count what is held and owed outside the plan" do
    paid_off = at(2031, 4)
    wealth = RetirementPlan::Timeline::Wealth.new(other: ->(_) { 50_000 }, debts: ->(month) { month == :today || month < paid_off ? 1_000 : 0 })

    moments = simulate(metric("m", "reaches", 180_000, metric: "net_worth"), metric("free", "falls_to", 0, metric: "debt"), wealth: wealth).moments
    assert_equal [ [ 2028, 12 ], [ 2031, 4 ] ], moments.values_at("m", "free").map { [ _1.year, _1.month ] }
  end

  test "criteria are read from first to last, not and before or" do
    never = criterion("metric", "reaches", metric: "savings", target: "today", amount: 10**9)
    milestone = Milestone.new(id: "m", criteria: [ criterion("year", "in", year: 2027), never.with(joiner: "or"), never.with(joiner: "and") ])

    assert_nil simulate(milestone).moments["m"]
  end

  test "an amount not before a year waits for that year's first day" do
    milestone = Milestone.new(id: "m", criteria: [ criterion("metric", "reaches", metric: "savings", target: "today", amount: 110_000), criterion("year", "in", year: 2032) ])

    assert_equal [ 2032, 1, at(2032) ], simulate(milestone).moments["m"].then { [ _1.year, _1.month, _1.from ] }
  end

  test "an amount before a year is missed once the year has come" do
    early = ->(year) { Milestone.new(id: "m", criteria: [ criterion("metric", "reaches", metric: "savings", target: "today", amount: 130_000), criterion("year", "before", year: year) ]) }

    assert_equal 2028, simulate(early.call(2029)).moments["m"].year
    assert_nil simulate(early.call(2028)).moments["m"]
  end

  test "a milestone follows another, or retirement, by some years" do
    moments = simulate(year("house", 2030), after("sell", "house", 10), after("ready", "retirement", -2),
                       metric("rich", "reaches", 130_000), after("party", "rich", 2)).moments

    assert_equal [ 2040, 2048, 2030 ], moments.values_at("sell", "ready", "party").map(&:year)
  end

  test "milestones that wait on each other never come, and neither does one waiting on a missing one" do
    moments = simulate(after("a", "b", 0), after("b", "a", 0), after("c", "gone", 1)).moments

    assert_equal [ "retirement" ], moments.keys
  end

  test "starts and ends: from, after, until and through, moved by years" do
    moments = simulate(year("house", 2030), metric("rich", "reaches", 130_000)).moments
    timeline = RetirementPlan::Timeline

    assert_equal [ at(2030), at(2031), at(2032) ], [ [ "from", 0 ], [ "after", 0 ], [ "from", 2 ] ].map { |edge| timeline.start_of([ "house", *edge ], moments) }
    assert_equal [ at(2029, 12), at(2030, 12), at(2028, 12) ], [ [ "until", 0 ], [ "through", 0 ], [ "until", -1 ] ].map { |edge| timeline.end_of([ "house", *edge ], moments) }
    assert_equal [ at(2029), at(2030) ], %w[from after].map { |edge| timeline.start_of([ "rich", edge, 0 ], moments) }
    assert_equal [ at(2028, 12), at(2028, 12) ], %w[until through].map { |edge| timeline.end_of([ "rich", edge, 0 ], moments) }
  end

  test "what starts at a milestone never reached never starts, and what ends at one never ends" do
    income = Stream.new(kind: "income", annual_amount: 2_000, end_link: [ "never", "until", 0 ])
    sim = simulate(year("never", 2100), streams: [ spending(5_000, start_link: [ "never", "from", 0 ]), income ])

    assert_equal [ 12_000 ], sim.rows.first(20).map(&:contribution).uniq
  end

  test "what is tied to retirement moves with it" do
    streams = [ Stream.new(kind: "income", annual_amount: 5_000, end_link: [ "retirement", "until", 0 ]), spending(1_000, start_link: [ "retirement", "from", 0 ]) ]

    [ 2028, 2030 ].each do |retirement_year|
      rows = simulate(streams: streams, retirement_year: retirement_year).rows.index_by(&:year)
      assert_equal [ 15_000, 0 ], [ rows[retirement_year - 1].contribution, rows[retirement_year].contribution ]
      assert_equal [ 0, 1_000 ], [ rows[retirement_year - 1].withdrawal, rows[retirement_year].withdrawal ]
    end
  end

  test "spending counts towards retirement when dates place it, not while it waits on money" do
    last = ->(link, *milestones) { RetirementPlan::Timeline.last_spending_year([ spending(1, start_link: link) ], 2070, first_year: 2026, milestones: milestones, retirement_year: 2050) }

    assert_equal 2070, last.call([ "retirement", "from", 0 ])
    assert_equal 2070, last.call([ "house", "from", 0 ], year("house", 2030))
    assert_nil last.call([ "rich", "from", 0 ], metric("rich", "reaches", 1))
  end

  test "the solver and the simulated markets run on settled milestones" do
    inputs = { as_of: AS_OF, current_assets: 100_000, annual_contribution: 10_000, expected_annual_return: 0, inflation_rate: 0, birth_year: 1980, end_age: 90,
               milestones: [ metric("rich", "reaches", 130_000) ], wealth: nil, streams: [ spending(5_000), spending(1_000, start_link: [ "rich", "from", 0 ]) ] }
    solution = RetirementPlan::Solver.new(**inputs).call
    run = RetirementPlan::MonteCarlo.new(simulation_inputs: inputs, retirement_year: solution.retirement_year, retirement_on: solution.retirement_on, annual_income: 50_000, savings_rate: "0.2",
                                         volatility: 0, seed: 1, paths: 1)

    assert solution.retirement_year
    assert_equal 1.0, run.success_rate
    assert_equal 0.0, run.success_rate(retirement_year: solution.retirement_year - 1)
  end

  test "a milestone can follow what one account holds" do
    pots = { "cash" => :cash, "401k" => :retirement }.map { |id, kind| RetirementPlan::AccountPool::Pot.new(id: id, kind: kind, growth_rate: 0.to_d) }
    detail = RetirementPlan::Simulation::Accounts.new(pool: RetirementPlan::AccountPool.new(pots, savings_to: "401k"), balances: { "cash" => 60_000.to_d, "401k" => 40_000.to_d })
    follows = ->(account_id, amount) { metric("m", "reaches", amount, metric: "account", account_id: account_id) }

    # 10,000 a year goes into the 401(k), and none into cash.
    assert_equal 2028, simulate(follows.call("401k", 70_000), account_detail: detail).moments["m"].year
    assert simulate(follows.call("cash", 60_000), account_detail: detail).moments["m"].reached_already
    assert_nil simulate(follows.call("cash", 60_001), account_detail: detail).moments["m"]
    assert_nil simulate(follows.call("another", 0), account_detail: detail).moments["m"]
  end

  private
    def criterion(subject, operator, **options)
      Criterion.new(subject: subject, operator: operator, **options)
    end

    def at(...) = RetirementPlan::Timeline.month_at(...)

    def year(id, year, month = 1)
      Milestone.new(id: id, criteria: [ criterion("year", "in", year: year, month: month) ])
    end

    def after(id, other, offset)
      Milestone.new(id: id, criteria: [ criterion("milestone", "at", milestone_id: other, offset: offset) ])
    end

    def metric(id, operator, amount, metric: "savings", target: "today", account_id: nil)
      Milestone.new(id: id, criteria: [ criterion("metric", operator, metric: metric, target: target, amount: BigDecimal(amount), account_id: account_id) ])
    end

    def spending(amount, **options)
      Stream.new(kind: "expense", annual_amount: amount, **options)
    end

    def simulate(*milestones, streams: [], wealth: nil, **overrides)
      RetirementPlan::Timeline.simulate(milestones: milestones, wealth: wealth, **{
        as_of: AS_OF, current_assets: 100_000, annual_contribution: 10_000, expected_annual_return: 0, inflation_rate: 0,
        streams: streams, retirement_year: 2050, birth_year: 1980, end_age: 90
      }.merge(overrides))
    end
end
