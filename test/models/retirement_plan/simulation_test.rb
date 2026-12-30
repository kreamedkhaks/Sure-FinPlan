require "test_helper"

class RetirementPlan::SimulationTest < ActiveSupport::TestCase
  # 1 January: the whole first year is still ahead, so the hand-computed
  # tables below count it in full. The tests on a later reference date say so.
  AS_OF = Date.new(2026, 1, 1)
  Stream = RetirementPlan::Simulation::Stream

  test "0% return and no inflation: each year adds the contribution and nothing compounds" do
    sim = simulation(expected_annual_return: 0, annual_contribution: 10_000)

    assert_equal [ 110_000, 120_000, 130_000 ], sim.rows.first(3).map(&:end_value)
  end

  # A twelfth of the 10,000 goes in at each month's end, and grows from then on.
  test "5% return with no inflation matches a month-by-month table to the cent" do
    sim = simulation(expected_annual_return: BigDecimal("0.05"), annual_contribution: 10_000)

    assert_equal %w[115227.15 131215.65 148003.58], sim.rows.first(3).map { |r| r.end_value.round(2).to_s("F") }
  end

  # 100,000 at 5%, a contribution of 10,000 that grows with 3% inflation. Paid
  # in twelfths, a year's comes to 1.022715 of it by the year's end:
  #   year 1: 100,000.00 × 1.05 + 10,000 × 1.022715 = 115,227.15  → ÷ 1.03   = 111,871.02
  #   year 2: 115,227.15 × 1.05 + 10,300 × 1.022715 = 131,522.47  → ÷ 1.0609 = 123,972.54
  #   year 3: 131,522.47 × 1.05 + 10,609 × 1.022715 = 148,948.57  → ÷ 1.092727 = 136,309.04
  test "3% inflation matches a hand-computed table, nominal and in today's money" do
    sim = simulation(expected_annual_return: BigDecimal("0.05"), inflation_rate: BigDecimal("0.03"), annual_contribution: 10_000)
    rows = sim.rows.first(3)

    assert_equal %w[115227.15 131522.47 148948.57], rows.map { |r| r.end_value.round(2).to_s("F") }
    assert_equal %w[111871.02 123972.54 136309.04], rows.map { |r| r.end_value_real.round(2).to_s("F") }
  end

  test "each line's amount is a whole year of it in today's money, and pay stops on the retirement date" do
    lines = [
      Stream.new(id: "pay", kind: "income", annual_amount: 100_000, end_year: 2030, working: true),
      Stream.new(id: "rent", kind: "expense", annual_amount: 12_000, start_year: 2028),
      Stream.new(id: "fixed", kind: "expense", annual_amount: 1_000, indexed: false)
    ]
    sim = simulation(as_of: Date.new(2026, 12, 30), inflation_rate: BigDecimal("0.03"), retirement_year: 2030, retirement_on: Date.new(2030, 7, 2), streams: lines)

    assert_equal({ "pay" => 100_000, "fixed" => 1_000 }, sim.line_amounts_in(2026).transform_values { |amount| amount.round.to_i })
    assert_equal 12_000, sim.line_amounts_in(2028).fetch("rent").round
    assert_operator sim.line_amounts_in(2028).fetch("fixed"), :<, 1_000
    assert_equal (100_000 * 182 / 365.0).round, sim.line_amounts_in(2030).fetch("pay").round
    assert_not_includes sim.line_amounts_in(2031), "pay"
  end

  test "a line's amount in a year it starts or stops in is for its months" do
    lines = [
      Stream.new(id: "school", kind: "expense", annual_amount: 12_000, start_year: 2027, start_month: 9, end_year: 2028, end_month: 6),
      Stream.new(id: "job", kind: "income", annual_amount: 12_000, start_year: 2030, start_month: 4, end_year: 2030, working: true)
    ]
    sim = simulation(retirement_year: 2030, retirement_on: Date.new(2030, 7, 1), streams: lines)

    assert_equal [ 4_000, 6_000 ], [ 2027, 2028 ].map { |year| sim.line_amounts_in(year).fetch("school").round }
    assert_in_delta 12_000 * (181 / 365.0 - 3 / 12.0), sim.line_amounts_in(2030).fetch("job"), 0.01
  end

  # A twelfth of the 40,000 leaves as each month starts, so what is left keeps
  # growing: taken out whole on 1 January it would leave 63,000.
  test "a withdrawal comes out a month at a time, before that month's growth" do
    sim = simulation(expected_annual_return: BigDecimal("0.05"), retirement_year: AS_OF.year,
                     streams: [ Stream.new(kind: "expense", annual_amount: 40_000) ])

    assert_equal BigDecimal("40000"), sim.rows.first.withdrawal
    assert_equal "63924.74", sim.rows.first.end_value.round(2).to_s("F")
  end

  test "before retirement nothing is withdrawn for seeded spending; from the retirement year it is" do
    sim = simulation(retirement_year: AS_OF.year + 2, streams: [ Stream.new(kind: "expense", annual_amount: 1_000, seeded: true) ])

    assert_equal [ 0, 0, 1_000, 1_000 ], sim.rows.first(4).map(&:withdrawal)
    assert_equal [ 10_000, 10_000, 0, 0 ], sim.rows.first(4).map(&:contribution)
  end

  test "a pension is set against spending, and a surplus is reinvested rather than withdrawn as a negative" do
    sim = simulation(retirement_year: AS_OF.year, streams: [
      Stream.new(kind: "expense", annual_amount: 30_000),
      Stream.new(kind: "income", annual_amount: 10_000),
      Stream.new(kind: "income", annual_amount: 35_000, start_year: AS_OF.year + 1)
    ])

    assert_equal [ 20_000, 0 ], sim.rows.first(2).map(&:withdrawal)
    assert_equal [ 0, 15_000 ], sim.rows.first(2).map(&:contribution)
  end

  test "a one-off amount comes out in its year only, before retirement" do
    sim = simulation(retirement_year: AS_OF.year + 5,
                     streams: [ Stream.new(kind: "one_off", annual_amount: 25_000, start_year: AS_OF.year + 1) ])

    assert_equal [ 0, 25_000, 0 ], sim.rows.first(3).map(&:withdrawal)
  end

  # Retired from this year, spending covered exactly by a pension, so the
  # one-off is the only flow: it must come out, not go back in as savings.
  test "a one-off in a retirement year is withdrawn, not reinvested" do
    sim = simulation(retirement_year: AS_OF.year, streams: [
      Stream.new(kind: "expense", annual_amount: 10_000),
      Stream.new(kind: "income", annual_amount: 10_000),
      Stream.new(kind: "one_off", annual_amount: 25_000, start_year: AS_OF.year + 1)
    ])

    assert_equal [ 0, 25_000, 0 ], sim.rows.first(3).map(&:withdrawal)
    assert_equal [ 0, 0, 0 ], sim.rows.first(3).map(&:contribution)
    assert_equal BigDecimal("75000"), sim.rows.second.end_value
  end

  test "a repeating one-off comes round every so many years, up to its end year" do
    car = Stream.new(kind: "one_off", annual_amount: 30_000, start_year: AS_OF.year + 1, every_years: 3, end_year: AS_OF.year + 8)
    sim = simulation(current_assets: 1_000_000, streams: [ car ])

    assert_equal [ 1, 4, 7 ], sim.rows.select { |row| row.withdrawal.positive? }.map { |row| row.year - AS_OF.year }
  end

  test "a repeating one-off that began before the plan keeps its rhythm" do
    sim = simulation(current_assets: 1_000_000, streams: [ Stream.new(kind: "one_off", annual_amount: 1, start_year: AS_OF.year - 5, every_years: 8) ])

    assert_equal [ 3, 11 ], sim.rows.select { |row| row.withdrawal.positive? }.first(2).map { |row| row.year - AS_OF.year }
  end

  test "the last year with spending counts a one-off's last time round" do
    last = ->(**car) { RetirementPlan::Simulation.last_spending_year([ Stream.new(kind: "one_off", annual_amount: 1, start_year: 2030, **car) ], 2050, first_year: 2026) }

    assert_equal 2030, last.call
    assert_equal 2046, last.call(every_years: 8)
    assert_equal 2038, last.call(every_years: 8, end_year: 2045)
  end

  test "one-off income goes in whole in its year, on top of what is saved" do
    sim = simulation(streams: [ Stream.new(kind: "one_off_income", annual_amount: 50_000, start_year: AS_OF.year + 1) ])

    assert_equal [ 10_000, 60_000, 10_000 ], sim.rows.first(3).map(&:contribution)
    assert_equal [ 0, 0, 0 ], sim.rows.first(3).map(&:withdrawal)
  end

  test "one-off income pays for the year's one-offs and spending before anything is drawn" do
    streams = [ Stream.new(kind: "expense", annual_amount: 40_000), Stream.new(kind: "one_off", annual_amount: 25_000),
                Stream.new(kind: "one_off_income", annual_amount: 100_000) ]
    row = simulation(current_assets: 0, retirement_year: AS_OF.year, streams: streams).rows.first

    assert_equal [ 35_000, 0 ], [ row.contribution, row.withdrawal ]
  end

  # 1,000 at 3% inflation plus 2%: 1,000 × 1.05² = 1,102.50; minus 1%: 1,000 × 1.02² = 1,040.40.
  test "a stream grows faster or slower than inflation by its own rate" do
    { "0.02" => "1102.5", "-0.01" => "1040.4" }.each do |growth, expected|
      sim = simulation(inflation_rate: BigDecimal("0.03"), retirement_year: AS_OF.year,
                       streams: [ Stream.new(kind: "expense", annual_amount: 1_000, growth_rate: BigDecimal(growth)) ])

      assert_equal expected, sim.rows.third.withdrawal.round(2).to_s("F")
    end
  end

  test "a growing stream valued before the plan's date catches up at its own rate" do
    stream = Stream.new(kind: "expense", annual_amount: 1_000, growth_rate: BigDecimal("0.02"), valued_on: Date.new(2025, 1, 1))
    options = { inflation_rate: BigDecimal("0.03"), retirement_year: AS_OF.year }
    carried = RetirementPlan::Simulation.value_streams_on([ stream ], as_of: AS_OF, inflation_rate: BigDecimal("0.03"))

    [ [ stream ], carried ].each { |streams| assert_equal 1_050, simulation(streams: streams, **options).rows.first.withdrawal }
  end

  # Pay 100,000 less 90,000 spent, at 3% inflation and a 2% raise on top:
  #   year 2: 105,000 − 92,700 = 12,300. Half pay in year 3: 110,250 − 95,481
  #   = 14,769 less the 55,125 not earned = −40,356, out of the portfolio.
  test "savings that change along the way go in, or come out, year by year" do
    savings = RetirementPlan::Savings.new(annual_income: 100_000, annual_expenses: 90_000, pay_growth_rate: "0.02",
                                          part_time: RetirementPlan::Savings::PartTime.new(share: BigDecimal("0.5"), from: AS_OF.year + 2, to: AS_OF.year + 2))
    rows = simulation(inflation_rate: BigDecimal("0.03"), savings: savings).rows

    assert_equal [ 10_000, 12_300, 0 ], rows.first(3).map(&:contribution)
    assert_equal [ 0, 0, 40_356 ], rows.first(3).map(&:withdrawal)
  end

  test "from retirement on, changing savings add nothing" do
    savings = RetirementPlan::Savings.new(annual_income: 100_000, annual_expenses: 90_000, pay_growth_rate: "0.02")

    assert_equal [ 0, 0 ], simulation(savings: savings, retirement_year: AS_OF.year).rows.first(2).map(&:contribution)
  end

  test "a stream with an end year stops after that year" do
    sim = simulation(retirement_year: AS_OF.year,
                     streams: [ Stream.new(kind: "expense", annual_amount: 12_000, end_year: AS_OF.year + 1) ])

    assert_equal [ 12_000, 12_000, 0 ], sim.rows.first(3).map(&:withdrawal)
  end

  test "an indexed stream grows with inflation from today; an unindexed one does not" do
    sim = simulation(retirement_year: AS_OF.year, inflation_rate: BigDecimal("0.03"), streams: [
      Stream.new(kind: "expense", annual_amount: 10_000, indexed: true),
      Stream.new(kind: "expense", annual_amount: 5_000, indexed: false)
    ])

    assert_equal [ BigDecimal("15000"), BigDecimal("15300"), BigDecimal("15609") ], sim.rows.first(3).map(&:withdrawal)
  end

  test "the table runs to the end age, and the age is the year minus the birth year" do
    sim = simulation(birth_year: 1980, end_age: 90)

    assert_equal AS_OF.year, sim.rows.first.year
    assert_equal 2070, sim.rows.last.year
    assert_equal [ 46, 90 ], [ sim.rows.first.age, sim.rows.last.age ]
  end

  # 50,000 at 0% with 20,000 a year of spending from today: 30,000 after the
  # first year, 10,000 after the second, and the third year's 20,000 cannot be
  # met from the 10,000 left. The money runs out in the third year, at 48.
  test "the money runs out in the first year a withdrawal cannot be met, and the balance stays at zero" do
    sim = simulation(current_assets: 50_000, annual_contribution: 0, retirement_year: AS_OF.year, birth_year: 1980,
                     streams: [ Stream.new(kind: "expense", annual_amount: 20_000) ])

    assert_not sim.survives?
    assert_equal 48, sim.depletion_age
    assert_equal AS_OF.year + 2, sim.depletion_year
    assert_equal [ 30_000, 10_000, 0, 0 ], sim.rows.first(4).map(&:end_value)
  end

  # 40,000 at 0% with 20,000 a year: the second year's withdrawal takes the
  # last 20,000, which is met, and only the third year's cannot be.
  test "a withdrawal that takes exactly what is left is met" do
    sim = simulation(current_assets: 40_000, annual_contribution: 0, retirement_year: AS_OF.year,
                     streams: [ Stream.new(kind: "expense", annual_amount: 20_000) ])

    assert_equal AS_OF.year + 2, sim.depletion_year
    assert_equal [ 20_000, 0 ], sim.rows.first(2).map(&:end_value)
  end

  test "a plan that never runs short survives, with no depletion age" do
    sim = simulation(current_assets: 1_000_000, retirement_year: AS_OF.year, birth_year: 1980,
                     streams: [ Stream.new(kind: "expense", annual_amount: 1_000) ])

    assert sim.survives?
    assert_nil sim.depletion_age
  end

  # Born 1935 with an end age of 90: the plan ended in 2025. With no years to
  # run, no withdrawal is ever tested, so `survives?` would answer true.
  test "an end-age year before the reference year is refused, and the end-age year itself is not" do
    assert_raises(ArgumentError) { simulation(birth_year: 1935, end_age: 90) }
    assert_equal [ AS_OF.year ], simulation(birth_year: 1936, end_age: 90).rows.map(&:year)
  end

  # The reference date is an argument: two runs on different days, with no
  # query and no request, must give the same rows and the same solved year.
  test "the simulation and solver read neither the clock, the database nor the current request" do
    Current.expects(:user).never
    Current.expects(:family).never
    streams = [ Stream.new(kind: "expense", annual_amount: 30_000), Stream.new(kind: "one_off", annual_amount: 5_000, start_year: 2030) ]
    inputs = { as_of: AS_OF, current_assets: 100_000, annual_contribution: 10_000, expected_annual_return: BigDecimal("0.05"),
               inflation_rate: BigDecimal("0.02"), streams: streams, birth_year: 1980, end_age: 90 }

    runs = [ Date.new(2026, 3, 1), Date.new(2031, 9, 30) ].map do |today|
      travel_to(today) do
        figures = nil
        assert_queries_count(0) do
          sim = RetirementPlan::Simulation.new(**inputs, retirement_year: 2040)
          figures = [ sim.rows, sim.survives?, sim.depletion_age, RetirementPlan::Solver.new(**inputs).call ]
        end
        figures
      end
    end

    assert_equal runs.first, runs.last
  end

  # --- The first year -------------------------------------------------------

  # From 2 July 2026, 5 months and 30 of July's 31 days are left: 0.49731 of a
  # year. At 0% it adds 4,973.12 of contribution, not a whole 10,000.
  test "the first year counts only the part of the year left from the reference date" do
    sim = simulation(as_of: Date.new(2026, 7, 2), annual_contribution: 10_000)

    assert_equal %w[104973.12 114973.12], sim.rows.first(2).map { |r| r.end_value.round(2).to_s("F") }
  end

  # 100,000 at 5% from 2 July: the first year grows by 1.05^0.49731.
  test "the first year's growth compounds over the part of the year left" do
    sim = simulation(as_of: Date.new(2026, 7, 2), annual_contribution: 0, expected_annual_return: BigDecimal("0.05"))

    assert_equal "102456.07", sim.rows.first.end_value.round(2).to_s("F")
    assert_equal "107578.87", sim.rows.second.end_value.round(2).to_s("F")
  end

  # Retired, spending 36,500 a year from 2 July: 18,151.88 of it falls in 2026.
  # A one-off is a single payment, so it comes out whole.
  test "spending in the first year is the part of the year left; a one-off is paid whole" do
    sim = simulation(as_of: Date.new(2026, 7, 2), retirement_year: 2026, streams: [
      Stream.new(kind: "expense", annual_amount: 36_500),
      Stream.new(kind: "one_off", annual_amount: 5_000)
    ])

    assert_equal "23151.88", sim.rows.first.withdrawal.round(2).to_s("F")
    assert_equal "36500.0", sim.rows.second.withdrawal.round(2).to_s("F")
  end

  # The reviewer's case: 100,000 with 10,000 a year at 7%. From 31 December
  # 2026 only that day is left of 2026, so 2027 ends where it does from
  # 1 January 2027, give or take a day's growth and contribution. Counting the
  # whole of 2026 put it a whole year's growth and contribution too high.
  test "a plan read on 31 December and on 1 January ends the next year within a day of each other" do
    inputs = { annual_contribution: 10_000, expected_annual_return: BigDecimal("0.07"), retirement_year: 2040 }
    dec31 = simulation(**inputs, as_of: Date.new(2026, 12, 31))
    jan1 = simulation(**inputs, as_of: Date.new(2027, 1, 1))

    assert_equal "117316.91", jan1.rows.first.end_value.round(2).to_s("F")
    assert_in_delta 117_316.91, dec31.rows.find { _1.year == 2027 }.end_value, 60
  end

  # The contribution is in today's money and grows from the reference date:
  # read on 31 December 2026, 2027's 10,000 has grown one day, 10,000 x
  # 1.03^(1/372) = 10,000.79, not a whole year to 10,300. Each later year
  # adds a whole year. The day left of 2026 saves 10,000 / 372 = 26.88, with
  # no inflation yet.
  test "the contribution grows with inflation from the reference date, not the first calendar year" do
    sim = simulation(as_of: Date.new(2026, 12, 31), annual_contribution: 10_000, inflation_rate: BigDecimal("0.03"))
    by_year = sim.rows.index_by(&:year)

    assert_equal "26.88", by_year[2026].contribution.round(2).to_s("F")
    assert_equal "10000.79", by_year[2027].contribution.round(2).to_s("F")
    assert_equal "10300.82", by_year[2028].contribution.round(2).to_s("F")
  end

  # In today's money the first year deflates by the part of the year left,
  # not a whole year: 100,000 at 0% with 3% inflation from 2 July.
  test "the first year's value in today's money deflates by the part of the year left" do
    sim = simulation(as_of: Date.new(2026, 7, 2), annual_contribution: 0, inflation_rate: BigDecimal("0.03"))

    assert_equal "98540.76", sim.rows.first.end_value_real.round(2).to_s("F")
  end

  # --- Streams before retirement ---------------------------------------------

  # An expense the user adds runs before retirement too: it comes out of
  # the 10,000 contribution, and what the contribution cannot cover comes out
  # of the portfolio. Income adds to the contribution.
  test "a manual expense or income before retirement moves the contribution" do
    sim = simulation(retirement_year: 2045, streams: [
      Stream.new(kind: "expense", annual_amount: 20_000, start_year: 2030, end_year: 2033),
      Stream.new(kind: "income", annual_amount: 12_000, start_year: 2028)
    ])
    by_year = sim.rows.index_by(&:year)

    assert_equal [ 10_000, 0 ], [ by_year[2027].contribution, by_year[2027].withdrawal ]
    assert_equal [ 22_000, 0 ], [ by_year[2028].contribution, by_year[2028].withdrawal ]
    assert_equal [ 2_000, 0 ], [ by_year[2030].contribution, by_year[2030].withdrawal ]
    assert_equal [ 22_000, 0 ], [ by_year[2034].contribution, by_year[2034].withdrawal ]
  end

  test "a manual expense larger than the contribution before retirement is drawn from the portfolio" do
    sim = simulation(retirement_year: 2045, streams: [ Stream.new(kind: "expense", annual_amount: 25_000, start_year: 2027, end_year: 2027) ])
    row = sim.rows.find { _1.year == 2027 }

    assert_equal [ 0, 15_000 ], [ row.contribution, row.withdrawal ]
  end

  # Seeded streams are today's living costs and loan repayments, which the
  # contribution is already what is left after paying.
  test "a seeded stream does not move the contribution before retirement" do
    sim = simulation(retirement_year: 2045, streams: [
      Stream.new(kind: "expense", annual_amount: 30_000, seeded: true),
      Stream.new(kind: "expense", annual_amount: 6_000, indexed: false, seeded: true)
    ])

    assert_equal [ 10_000, 10_000 ], sim.rows.first(2).map(&:contribution)
    assert_equal [ 0, 0 ], sim.rows.first(2).map(&:withdrawal)
  end

  # --- A stream's valuation date ---------------------------------------------

  # Entered as 10,000 on 1 January 2025 and read a year later at 3%
  # inflation, it is 10,300 in 2026: the year since it was entered is not lost.
  test "an indexed stream grows from the date its amount is valued on" do
    sim = simulation(retirement_year: 2026, inflation_rate: BigDecimal("0.03"), streams: [
      Stream.new(kind: "expense", annual_amount: 10_000, valued_on: Date.new(2025, 1, 1)),
      Stream.new(kind: "expense", annual_amount: 1_000, valued_on: Date.new(2025, 1, 1), indexed: false)
    ])

    assert_equal [ BigDecimal("11300"), BigDecimal("11609") ], sim.rows.first(2).map(&:withdrawal)
  end

  # At 10% inflation and no return, 10,000 of income entered and read on
  # 31 December 2026 pays what a 10,000 contribution read that day saves in
  # 2027: a day's inflation, 10,002.56, not a whole year's 11,000. Entered
  # and read on 1 January 2027, both are today's 10,000.
  test "an indexed stream valued on the reference date grows as the contribution does" do
    inputs = { annual_contribution: 0, inflation_rate: BigDecimal("0.1"), retirement_year: 2040 }
    income = { kind: "income", annual_amount: 10_000 }
    dec31 = Date.new(2026, 12, 31)
    jan1 = Date.new(2027, 1, 1)

    stream_dec31 = simulation(**inputs, as_of: dec31, streams: [ Stream.new(**income, valued_on: dec31) ])
    contribution_dec31 = simulation(**inputs, as_of: dec31, annual_contribution: 10_000)
    stream_jan1 = simulation(**inputs, as_of: jan1, streams: [ Stream.new(**income, valued_on: jan1) ])

    assert_equal [ "10002.56", "10002.56", "10000.0" ],
      [ stream_dec31, contribution_dec31, stream_jan1 ].map { _1.rows.find { |row| row.year == 2027 }.contribution.round(2).to_s("F") }
  end

  # The solver and Monte Carlo build many simulations from one set of
  # streams, so the plan carries each indexed amount to the reference date
  # once. The rows come out the same as from the streams as stored.
  test "streams valued on the reference date up front give the same rows" do
    as_of = Date.new(2026, 7, 2)
    streams = [
      Stream.new(kind: "expense", annual_amount: 10_000, valued_on: Date.new(2025, 3, 1)),
      Stream.new(kind: "income", annual_amount: 4_000, valued_on: Date.new(2026, 1, 1)),
      Stream.new(kind: "expense", annual_amount: 1_000, valued_on: Date.new(2025, 3, 1), indexed: false)
    ]
    valued = RetirementPlan::Simulation.value_streams_on(streams, as_of: as_of, inflation_rate: BigDecimal("0.03"))
    inputs = { as_of: as_of, inflation_rate: BigDecimal("0.03"), retirement_year: 2026 }

    assert_equal [ as_of, as_of, Date.new(2025, 3, 1) ], valued.map(&:valued_on)
    assert_equal BigDecimal("1000"), valued.last.annual_amount
    assert_equal simulation(**inputs, streams: streams).rows.map { _1.withdrawal.round(8) },
      simulation(**inputs, streams: valued).rows.map { _1.withdrawal.round(8) }
  end

  # Valued on 31 December 2026 and read the next morning, the stored stream
  # pays the same in 2027 and 2028 as it did read the day before.
  test "a stored stream reads the same on 31 December and 1 January" do
    inputs = { annual_contribution: 0, inflation_rate: BigDecimal("0.1"), retirement_year: 2040,
               streams: [ Stream.new(kind: "income", annual_amount: 10_000, valued_on: Date.new(2026, 12, 31)) ] }
    dec31 = simulation(**inputs, as_of: Date.new(2026, 12, 31)).rows.index_by(&:year)
    jan1 = simulation(**inputs, as_of: Date.new(2027, 1, 1)).rows.index_by(&:year)

    assert_equal [ "10002.56", "11002.82" ], [ dec31[2027], dec31[2028] ].map { _1.contribution.round(2).to_s("F") }
    assert_equal [ dec31[2027].contribution, dec31[2028].contribution ].map { _1.round(10) },
      [ jan1[2027].contribution, jan1[2028].contribution ].map { _1.round(10) }
  end

  # --- The retirement date --------------------------------------------------

  # 500,000 at 0%, 20,000 saved a year and 40,000 of seeded living costs,
  # retiring on 1 July 2030: six months save 10,000, which pays for the first of
  # the six retired months' 20,000. The other 10,000 is withdrawn.
  test "retiring on 1 July splits the retirement year into six months and six" do
    rows = dated_simulation(Date.new(2030, 7, 1)).rows.index_by(&:year)

    assert_equal 0, rows[2030].contribution
    assert_equal "10000.0", rows[2030].withdrawal.round(2).to_s("F")
    assert_equal "570000.0", rows[2030].end_value.round(2).to_s("F")
    assert_equal [ 20_000, 0 ], [ rows[2029].contribution, rows[2029].withdrawal ]
    assert_equal [ 0, 40_000 ], [ rows[2031].contribution, rows[2031].withdrawal ]
  end

  # All but a day of the year saves: 19,946.24, less 107.53 for the day.
  test "retiring on 31 December saves almost the whole year" do
    row = dated_simulation(Date.new(2030, 12, 31)).rows.find { _1.year == 2030 }

    assert_equal "19838.71", row.contribution.to_d.round(2).to_s("F")
    assert_equal 0, row.withdrawal
  end

  # Read on 1 March 2026: four months save before 1 July and six are retired.
  test "retiring in the reference year counts from the reference date" do
    row = dated_simulation(Date.new(2026, 7, 1), as_of: Date.new(2026, 3, 1)).rows.first

    assert_equal "13333.33", row.withdrawal.round(2).to_s("F")
  end

  test "half a leap year is six months as well" do
    row = dated_simulation(Date.new(2028, 7, 1)).rows.find { _1.year == 2028 }

    assert_equal "10000.0", row.withdrawal.round(2).to_s("F")
  end

  test "retiring on 1 January matches a whole-year retirement" do
    assert_equal dated_simulation(nil, retirement_year: 2030).rows, dated_simulation(Date.new(2030, 1, 1)).rows
  end

  # Read on 1 September, after the date: the four months left are all retired.
  test "a reference date after the retirement date retires the rest of the year" do
    dated = dated_simulation(Date.new(2026, 7, 1), as_of: Date.new(2026, 9, 1))

    assert_equal "13333.33", dated.rows.first.withdrawal.round(2).to_s("F")
    assert_equal dated_simulation(nil, as_of: Date.new(2026, 9, 1), retirement_year: 2026).rows, dated.rows
  end

  # Two shares of a year can add up to a hair over the whole.
  test "a manual stream across a split year is counted once" do
    [ Date.new(2026, 1, 3), Date.new(2026, 7, 1), Date.new(2026, 12, 31) ].each do |date|
      sim = dated_simulation(date, current_assets: 40_000, annual_contribution: 0,
                             streams: [ Stream.new(kind: "expense", annual_amount: 40_000, start_year: 2026, end_year: 2026) ])

      assert_equal 40_000, sim.rows.first.withdrawal
      assert_nil sim.depletion_year, "it has exactly enough"
    end
  end

  # At 0% growth and inflation, so that a year's flows are its months.
  test "a line runs from the start of one month to the end of another" do
    sim = month_simulation(Stream.new(kind: "expense", annual_amount: 12_000, start_year: 2027, start_month: 4, end_year: 2028, end_month: 2))

    assert_equal [ 9_000, 2_000, 0 ], [ 2027, 2028, 2029 ].map { |year| withdrawn(sim, year) }
    assert_equal [ 1, 4 ], sim.stretches[1].map(&:month)
    assert_equal 9_000, sim.living_costs_in(2027).round(6)
  end

  test "a line that stopped before the reference date is over, and one that starts later this year waits" do
    sim = month_simulation(Stream.new(kind: "expense", annual_amount: 12_000, end_year: 2026, end_month: 2),
                           Stream.new(kind: "expense", annual_amount: 24_000, start_year: 2026, start_month: 11), as_of: Date.new(2026, 7, 1))

    assert_equal [ 4_000, 24_000 ], [ 2026, 2027 ].map { |year| withdrawn(sim, year) }
  end

  test "a one-off is paid in its month, each time it comes round, and not once that is behind the plan" do
    car = Stream.new(kind: "one_off", annual_amount: 10_000, start_year: 2026, start_month: 5, every_years: 2, end_year: 2030, end_month: 3)
    paid = ->(as_of) { (2026..2030).map { |year| withdrawn(month_simulation(car, as_of: as_of), year) } }

    assert_equal [ 10_000, 0, 10_000, 0, 0 ], paid.(Date.new(2026, 1, 1))
    assert_equal [ 10_000, 0, 10_000, 0, 0 ], paid.(Date.new(2026, 5, 20))
    assert_equal [ 0, 0, 10_000, 0, 0 ], paid.(Date.new(2026, 6, 1))
    assert_equal 2028, RetirementPlan::Simulation.last_spending_year([ car ], 2040, first_year: 2026)
  end

  test "a one-off in July leaves the money to grow until then" do
    sim = month_simulation(Stream.new(kind: "one_off", annual_amount: 10_000, start_year: 2026, start_month: 7, indexed: false), expected_annual_return: "0.05".to_d)

    assert_in_delta (100_000 * 1.05**0.5 - 10_000) * 1.05**0.5, sim.rows.first.end_value, 0.001
  end

  test "the savings can be read at any month's end, and a December is its year's" do
    sim = month_simulation(Stream.new(kind: "expense", annual_amount: 12_000), inflation_rate: "0.03".to_d, as_of: Date.new(2026, 4, 1))

    # 1,000 a month in April's money, without any growth of the savings.
    assert_in_delta (100_000 - 3_000) / 1.03**0.25, sim.real_value_in(2026, 6), 0.01
    assert_equal sim.rows.first(3).map { |row| row.end_value_real.round(6) }, (2026..2028).map { |year| sim.real_value_in(year, 12).round(6) }
  end

  test "what a year sets aside for its later months counts until it is spent" do
    sim = month_simulation(Stream.new(kind: "income", annual_amount: 24_000, start_year: 2027, end_year: 2027, end_month: 6), Stream.new(kind: "expense", annual_amount: 12_000))

    assert_equal [ 88_000, 91_000, 94_000, 91_000, 88_000 ], [ [ 2026, 12 ], [ 2027, 3 ], [ 2027, 6 ], [ 2027, 9 ], [ 2027, 12 ] ].map { |month| sim.real_value_in(*month).round(6) }
  end

  test "a retirement date inside a month leaves no month without a figure" do
    sim = month_simulation(Stream.new(kind: "expense", annual_amount: 12_000, start_year: 2026), retirement_year: 2027, retirement_on: Date.new(2027, 7, 20), annual_contribution: 12_000)

    assert_equal (1..12).map { |month| [ 2027, month ] }.size, (1..12).filter_map { |month| sim.real_value_in(2027, month) }.size
    assert_equal sim.rows.second.end_value.round(6), sim.real_value_in(2027, 12).round(6)
  end

  # 1,000 a month until the car in May, which leaves April's 96,000 at 85,000.
  test "a year month by month shows what each one pays, and adds up to the year" do
    sim = month_simulation(Stream.new(kind: "expense", annual_amount: 12_000), Stream.new(kind: "one_off", annual_amount: 10_000, start_year: 2026, start_month: 5))
    months = sim.months_in(2026)

    assert_equal (1..12).to_a, months.map(&:month)
    assert_equal [ [ 1_000, 96_000 ], [ 11_000, 85_000 ], [ 1_000, 84_000 ] ], months[3..5].map { |month| [ month.withdrawal.round(6), month.end_value.round(6) ] }
    assert_months_add_up sim
  end

  test "months add up to their year with growth, part years, a retirement inside a month and money that runs out" do
    spending = Stream.new(kind: "expense", annual_amount: 30_000, start_year: 2027)
    [ Date.new(2027, 7, 1), Date.new(2027, 1, 20), Date.new(2027, 7, 20), Date.new(2027, 12, 30) ].each do |date|
      sim = month_simulation(spending, retirement_year: 2027, retirement_on: date, annual_contribution: 12_000, as_of: Date.new(2026, 4, 10),
                             expected_annual_return: "0.05".to_d, inflation_rate: "0.03".to_d)

      assert_equal (4..12).to_a, sim.months_in(2026).map(&:month)
      assert_equal (1..12).to_a, sim.months_in(2027).map(&:month)
      assert sim.months_in(sim.depletion_year).any? { |month| month.short.positive? }
      assert_months_add_up sim
    end
  end

  # Taking the 401(k) out before it opens costs a tenth.
  test "months on accounts count their fees and penalties" do
    pots = [ RetirementPlan::AccountPool::Pot.new(id: "cash", kind: :cash, growth_rate: "0.01".to_d),
             RetirementPlan::AccountPool::Pot.new(id: "401k", kind: :retirement, growth_rate: "0.05".to_d, fee_rate: "0.01".to_d, access_year: 2029, access_month: 7, penalty_rate: "0.1".to_d) ]
    accounts = RetirementPlan::Simulation::Accounts.new(pool: RetirementPlan::AccountPool.new(pots), balances: { "cash" => 20_000.to_d, "401k" => 80_000.to_d })
    sim = month_simulation(Stream.new(kind: "expense", annual_amount: 24_000), accounts: accounts)

    assert_equal [ 2_000, 2_222.22 ], [ 1, 12 ].map { |month| sim.months_in(2026)[month - 1].withdrawal.round(2) }
    assert_months_add_up sim
  end

  test "a part-time stretch of work changes pay in its months" do
    part_time = RetirementPlan::Savings::PartTime.new(share: "0.5".to_d, from: 2027, to: 2028, from_month: 10, to_month: 3)
    pay = Stream.new(kind: "income", annual_amount: 12_000, part_time: part_time)
    sim = month_simulation(pay)

    assert_equal [ 12_000, 10_500, 10_500, 12_000 ], (0..3).map { |n| sim.yearly_flows[n].first.round(6) }
    assert_equal "0.875".to_d, part_time.share_in(2027)
  end

  # Four years at 0% save 80,000, and six months of 2030 save 10,000. The
  # seeded living costs start on the date.
  test "the value at retirement is what has been saved by the date" do
    assert_equal "590000.0", dated_simulation(Date.new(2030, 7, 1)).value_at_retirement.round(2).to_s("F")
    assert_equal "505053.76", dated_simulation(Date.new(2026, 7, 1), as_of: Date.new(2026, 3, 31)).value_at_retirement.round(2).to_s("F"), "a day and three months from the reference date"
  end

  # From 2 July 2026 at 5% and 3% inflation: 105,646.16 on 1 January 2027, less
  # the 5,000 one-off, grows for six months. Those save 6,350 a year, some of it set aside for the
  # rest of the year's spending. The 106,367.68 is 103,277.79 in today's money.
  test "the value at retirement grows, saves, spends and deflates as the rows do" do
    sim = simulation(as_of: Date.new(2026, 7, 2), expected_annual_return: BigDecimal("0.05"), inflation_rate: BigDecimal("0.03"), retirement_year: 2027, retirement_on: Date.new(2027, 7, 1), streams: [
      Stream.new(kind: "expense", annual_amount: 3_650),
      Stream.new(kind: "one_off", annual_amount: 5_000, start_year: 2027, indexed: false)
    ])

    assert_equal "103277.79", sim.value_at_retirement.round(2).to_s("F")
  end

  test "a plan with no day left to save has no value at retirement" do
    assert_nil dated_simulation(nil, retirement_year: 2030).value_at_retirement
    assert_nil dated_simulation(Date.new(2030, 1, 1)).value_at_retirement
    assert_nil dated_simulation(Date.new(2026, 7, 1), as_of: Date.new(2026, 7, 1)).value_at_retirement
  end

  test "a retirement date outside the retirement year is refused" do
    assert_raises(ArgumentError) { dated_simulation(Date.new(2031, 7, 1), retirement_year: 2030) }
  end

  private
    def assert_months_add_up(sim)
      sim.rows.each do |row|
        months = sim.months_in(row.year)
        %i[contribution withdrawal growth].each { |figure| assert_in_delta row.public_send(figure), months.sum(&figure), 0.001, "#{figure} in #{row.year}" }
        %i[end_value end_value_real].each { |figure| assert_in_delta row.public_send(figure), months.last.public_send(figure), 0.001, "#{figure} in #{row.year}" }
      end
    end

    def dated_simulation(retirement_on, retirement_year: retirement_on.year, **overrides)
      simulation(current_assets: 500_000, annual_contribution: 20_000, retirement_year: retirement_year, retirement_on: retirement_on,
                 streams: [ Stream.new(kind: "expense", annual_amount: 40_000, seeded: true) ], **overrides)
    end

    # Retired from the start, so that spending comes out of the savings.
    def month_simulation(*streams, as_of: Date.new(2026, 1, 1), **overrides)
      simulation(as_of: as_of, annual_contribution: 0, retirement_year: 2026, streams: streams, **overrides)
    end

    def withdrawn(sim, year)
      sim.yearly_flows.fetch(year - sim.first_year).last.round(6)
    end

    def simulation(**overrides)
      RetirementPlan::Simulation.new(**{
        as_of: AS_OF,
        current_assets: 100_000,
        annual_contribution: 10_000,
        expected_annual_return: 0,
        inflation_rate: 0,
        streams: [],
        retirement_year: AS_OF.year + 100,
        birth_year: 1980,
        end_age: 90
      }.merge(overrides))
    end
end
