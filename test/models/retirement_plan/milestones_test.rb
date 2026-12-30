require "test_helper"

# The milestones on the way to financial independence.
class RetirementPlan::MilestonesTest < ActiveSupport::TestCase
  # 1 January, so 2026 counts as a whole year in the figures below.
  AS_OF = Date.new(2026, 1, 1)

  # FI number 300,000; 100,000 today; 10,000 a year saved at 5%; retiring in
  # 2046. Every figure below is hand-computed.
  # `path_retirement_year` retires the simulation's path in a different year
  # from the plan's, as a FIRE path drawn to its solved year does.
  # `retirement_on` retires it partway through a year, and `plan_on` moves only
  # the plan's own date.
  def milestones(inflation_rate: 0, fi_number: 300_000, retirement_on: nil, retirement_year: retirement_on&.year || 2046, path_retirement_year: nil,
                 plan_on: retirement_on || (Date.new(retirement_year, 1, 1) if retirement_year), **overrides)
    inputs = {
      as_of: AS_OF, current_assets: 100_000, annual_contribution: 10_000,
      expected_annual_return: BigDecimal("0.05"), inflation_rate: BigDecimal(inflation_rate.to_s),
      streams: [], birth_year: 1980, end_age: 90
    }.merge(overrides)
    simulation = RetirementPlan::Simulation.new(**inputs, retirement_year: path_retirement_year || retirement_year || 2046, retirement_on: retirement_on)

    RetirementPlan::Milestones.new(
      values: simulation.real_values, as_of: inputs[:as_of], current_assets: inputs[:current_assets], fi_number: fi_number,
      expected_annual_return: inputs[:expected_annual_return], inflation_rate: inputs[:inflation_rate],
      retirement_on: plan_on, path_retirement_on: simulation.retirement_on || Date.new(simulation.retirement_year, 1, 1),
      birth_year: inputs[:birth_year], value_at_retirement: simulation.value_at_retirement
    )
  end

  def find(list, key)
    list.find { |m| m.key == key }
  end

  test "a milestone the portfolio has already passed is reached, with no year" do
    list = milestones.all

    assert_equal [ true, nil ], find(list, "fi_25").then { |m| [ m.reached_already, m.year ] }
  end

  test "each other milestone lands in the first year whose value in today's money reaches it" do
    list = milestones.all

    # 165,630.91 in 2029, 245,405.69 in 2033, 316,328.85 in 2036.
    assert_equal [ 2029, 2033, 2036 ], %w[fi_50 fi_75 fi_100].map { |key| find(list, key).year }
    assert_equal 49, find(list, "fi_50").age
    assert_equal [ false ], %w[fi_50].map { |key| find(list, key).reached_already }
  end

  # 7,500 every three months, with no growth.
  test "a milestone and Coast FI land in the month they are reached" do
    list = milestones(annual_contribution: 30_000, expected_annual_return: 0, fi_number: 150_000, retirement_on: Date.new(2027, 11, 1)).all

    assert_equal [ [ 2026, 5 ], [ 2027, 8 ], [ 2027, 8 ] ], %w[fi_75 fi_100 coast].map { |key| find(list, key).then { |one| [ one.year, one.month ] } }
  end

  test "a milestone reached exactly on its threshold counts" do
    # With nothing saved 2029 ends at 100,000 x 1.05^4 = 121,550.625 exactly, so a
    # 50% of 243,101.25 is met to the cent.
    assert_equal 2029, find(milestones(annual_contribution: 0, fi_number: BigDecimal("243101.25")).all, "fi_50").year
  end

  test "Coast FI is the first year the value would grow, without further saving, to the FI number by retirement" do
    # 2027 ends at 131,215.65, and 300,000 / 1.05^18 is 124,656.20.
    # 2026 ends at 115,227.15, short of 300,000 / 1.05^19 = 118,720.19.
    assert_equal 2027, find(milestones.all, "coast").year
  end

  # 165,630.91 at the end of 2029 is 174,772.38 on 1 July 2030, once six months
  # have grown and 5,000 of the year's 10,000 is saved.
  # No earlier year is on course for that.
  test "a plan that reaches the whole FI number by a mid-year retirement reaches Coast FI that year" do
    coast = ->(fi_number) { find(milestones(fi_number: fi_number, retirement_on: Date.new(2030, 7, 1)).all, "coast") }

    assert_equal 2030, coast.(174_772).year
    assert_equal [ false, nil ], coast.(174_773).then { |milestone| [ milestone.reached_already, milestone.year ] }
  end

  # 100,000 and six months of 36,200 a year is 118,100 to the cent.
  test "a plan that has exactly the whole FI number on its date reaches it" do
    list = milestones(annual_contribution: 36_200, expected_annual_return: 0, fi_number: 118_100, retirement_on: Date.new(2026, 7, 1)).all

    assert_equal 2026, find(list, "coast").year
  end

  # 174,721.18 on 1 July 2030, with the 5,000 saved that year set aside for the
  # half a year of living costs that follows: the year ends below the number it
  # held that day.
  test "a number held on the retirement date is reached that year, though spending then takes it below" do
    costs = [ RetirementPlan::Simulation::Stream.new(kind: "expense", annual_amount: 40_000, seeded: true) ]
    years = ->(fi_number) do
      list = milestones(fi_number: fi_number, retirement_on: Date.new(2030, 7, 1), streams: costs).all
      %w[fi_75 fi_100 coast].map { |key| find(list, key).year }
    end

    assert_equal [ 2027, 2030, 2030 ], years.(174_721)
    assert_equal [ 2027, nil, nil ], years.(174_722)
  end

  # FIRE mode can draw a path that retires before the plan's date.
  test "a path that has already retired does not reach Coast FI on the plan's date" do
    list = ->(path) do
      RetirementPlan::Milestones.new(values: [], as_of: AS_OF, current_assets: 100_000, fi_number: 173_643, expected_annual_return: BigDecimal("0.05"), inflation_rate: 0,
                                     retirement_on: Date.new(2030, 7, 1), path_retirement_on: Date.new(path, 7, 1), birth_year: 1980, value_at_retirement: 173_643).all
    end

    assert_equal 2030, find(list.(2030), "coast").year
    assert_nil find(list.(2029), "coast").year
  end

  # 990,000 is worth 990,507 on 3 January. The year ends above 1,000,000,
  # on growth after retiring.
  test "growth after retirement does not reach Coast FI" do
    list = milestones(current_assets: 990_000, annual_contribution: 0, fi_number: 1_000_000, expected_annual_return: BigDecimal("0.10"), retirement_on: Date.new(2026, 1, 3),
                      streams: [ RetirementPlan::Simulation::Stream.new(kind: "expense", annual_amount: 40_000, seeded: true) ]).all

    assert_equal 2026, find(list, "fi_100").year, "the year ends past the number"
    assert_equal [ false, nil ], find(list, "coast").then { |coast| [ coast.reached_already, coast.year ] }
  end

  test "milestones and Coast FI are measured in today's money, at the real return" do
    list = milestones(inflation_rate: "0.03").all

    # 161,705.33 in today's money at the end of 2030. Nominally 2029 already
    # clears 150,000, which is the mistake this pins.
    assert_equal 2030, find(list, "fi_50").year
    # 258,694.62 against 300,000 x (1.03 / 1.05)^8 = 257,219.96; 2036's
    # 244,026.96 falls short of 252,320.53. At the nominal rate it would be 2028.
    assert_equal 2037, find(list, "coast").year
  end

  # From 31 December, today's 115,000 has one day of 2026 and 2027 to 2045
  # to grow, about 19 years, not 20: 300,000 / 1.05^19.003 is 118,705, so
  # it has not coasted yet. Counting 2026 as a whole year would set the bar
  # at 300,000 / 1.05^20 = 113,067 and call it reached.
  test "Coast FI already reached counts only the part of this year left" do
    m = find(milestones(as_of: Date.new(2026, 12, 31), current_assets: 115_000).all, "coast")

    assert_not m.reached_already
  end

  # From 1 January the whole of 2026 is left, so today's assets have 20
  # years to grow: the bar is 300,000 / 1.05^20 = 113,066.84, not
  # 300,000 / 1.05^19 = 118,720.19. 113,100 is above it and 113,000 below.
  test "Coast FI already reached from 1 January counts the whole of this year" do
    above = find(milestones(current_assets: 113_100).all, "coast")
    below = find(milestones(current_assets: 113_000).all, "coast")

    assert above.reached_already
    assert_not below.reached_already
  end

  test "Coast FI counts only the saving years, so a portfolio that only grows past the target after retiring never coasted" do
    # Retiring in 2030, the saving years end at 165,630.91 against a target of
    # 300,000 for 2029; the portfolio passes 300,000 only in the 2040s.
    m = find(milestones(retirement_year: 2030).all, "coast")

    assert_equal [ nil, false ], [ m.year, m.reached_already ]
  end

  # The path retires in 2027, the plan in 2046. 2026 is the only saving year
  # and ends at 115,227.15, short of 300,000 / 1.05^19 = 118,720.19. Retired, a
  # 20,000 pension from 2027 with no spending is reinvested, so 2027 ends past 141,000,
  # past 300,000 / 1.05^18 = 124,656.20, but nobody coasts in a year they are
  # already retired in. The target still runs to the plan's 2046.
  test "Coast FI stops at the path's retirement when the path retires before the plan does" do
    m = find(milestones(path_retirement_year: 2027, streams: [ RetirementPlan::Simulation::Stream.new(kind: "income", annual_amount: 20_000, start_year: 2027) ]).all, "coast")

    assert_equal [ nil, false ], [ m.year, m.reached_already ]
  end

  # The other side: a path retiring after the plan's date still stops the
  # saving years at the plan's, as before.
  test "Coast FI stops at the plan's retirement when the path retires later" do
    assert_nil find(milestones(retirement_year: 2030, path_retirement_year: 2046).all, "coast").year
    assert_equal 2027, find(milestones(retirement_year: 2046, path_retirement_year: 2050).all, "coast").year
  end

  # A traditional plan can keep a retirement date that has passed. There is no
  # saving year left to coast on, so there is no Coast FI to show, even with
  # assets above the FI number.
  test "a retirement year already past has no Coast FI" do
    list = milestones(retirement_year: 2025, current_assets: 400_000).all

    assert_nil find(list, "coast")
    assert_equal %w[fi_25 fi_50 fi_75 fi_100], list.map(&:key)
  end

  # Retiring this year, the target is the FI number itself (no years left to
  # grow) and there are no saving years left: 400,000 against 300,000 is
  # reached already; 100,000 is not, and has no year to reach it in. Nor is
  # 290,000: it would pass with a year's growth to come (300,000 / 1.05 =
  # 285,714), but retirement has already begun.
  test "a retirement year that is this year still has Coast FI" do
    reached = find(milestones(retirement_year: 2026, current_assets: 400_000).all, "coast")
    short = find(milestones(retirement_year: 2026, current_assets: 100_000).all, "coast")
    no_growth_left = find(milestones(retirement_year: 2026, current_assets: 290_000).all, "coast")

    assert_equal [ true, nil ], [ reached&.reached_already, reached&.year ]
    assert_equal [ false, nil ], [ short&.reached_already, short&.year ]
    assert_not no_growth_left.reached_already
  end

  # FI 1,000,000 at a 5% real return, retiring on 1 July 2030: the end of 2028
  # has 2029 and six months of 2030 to grow, so its target is
  # 1,000,000 / 1.05^1.5 = 929,428.67, where a whole year gives
  # 952,380.95. 2028 ends at 940,000, between the two.
  test "Coast FI is measured to the retirement date" do
    values = { 2026 => 500_000, 2027 => 600_000, 2028 => 940_000, 2029 => 940_000 }.map { |year, value| [ RetirementPlan::Timeline.month_at(year, 12), value ] }
    coast = ->(retirement_on) do
      find(RetirementPlan::Milestones.new(
        values: values, as_of: AS_OF, current_assets: 100_000, fi_number: 1_000_000, expected_annual_return: BigDecimal("0.05"), inflation_rate: 0,
        retirement_on: retirement_on, birth_year: 1980
      ).all, "coast")
    end

    assert_equal 2028, coast.(Date.new(2030, 7, 1)).year
    assert_nil coast.(Date.new(2030, 1, 1)).year, "a whole-year target of 952,380.95 is not reached"
  end

  # 300,000 / 1.05^20.5 = 110,342.13 from 1 January 2026, where a
  # whole-year target is 113,066.84.
  test "today's Coast target is measured to the retirement date" do
    reached = ->(assets, plan_on) do
      find(milestones(current_assets: assets, plan_on: plan_on).all, "coast").reached_already
    end

    assert reached.(111_000, Date.new(2046, 7, 1))
    assert_not reached.(110_000, Date.new(2046, 7, 1))
    assert_not reached.(111_000, Date.new(2046, 1, 1)), "a whole-year target of 113,066.84 is not reached"
  end

  # Read on 1 March 2026, retiring on 1 November 2026 at a 4% real return:
  # today's assets have the eight months to the date left to grow, so the target
  # is 1,000,000 / 1.04^(8/12) = 974,191.42, and 990,000 already coasts.
  # Retiring from 1 January it would be the FI number itself.
  test "Coast FI in the reference year is measured to the retirement date" do
    coast = ->(plan_on) do
      find(milestones(as_of: Date.new(2026, 3, 1), retirement_year: 2026, current_assets: 990_000, fi_number: 1_000_000,
                      expected_annual_return: BigDecimal("0.04"), plan_on: plan_on).all, "coast")
    end

    assert coast.(Date.new(2026, 11, 1)).reached_already
    assert_not coast.(Date.new(2026, 1, 1)).reached_already
    assert_not find(milestones(as_of: Date.new(2026, 3, 1), retirement_year: 2026, current_assets: 974_000, fi_number: 1_000_000,
                               expected_annual_return: BigDecimal("0.04"), plan_on: Date.new(2026, 11, 1)).all, "coast").reached_already,
               "974,000 is just short of 974,191.42"
  end

  # Read on 1 September, after a 1 July retirement this year: nothing is left
  # to grow, so the target is the FI number and exactly that much coasts.
  test "a retirement date already past this year leaves today's assets nothing to grow" do
    coast = find(milestones(as_of: Date.new(2026, 9, 1), retirement_year: 2026, current_assets: 1_000_000, fi_number: 1_000_000,
                            expected_annual_return: BigDecimal("0.04"), plan_on: Date.new(2026, 7, 1)).all, "coast")

    assert coast.reached_already
  end

  test "this year counts for Coast FI only while the plan still saves in it" do
    # The year ends above 1,000,000 each time; today's assets fall short of it.
    coast_year = ->(as_of, retirement_on, assets, contribution = 0) do
      coast = find(milestones(as_of: as_of, retirement_on: retirement_on, current_assets: assets, annual_contribution: contribution, fi_number: 1_000_000,
                              expected_annual_return: BigDecimal("0.10")).all, "coast")
      assert_not coast.reached_already
      coast.year
    end

    assert_nil coast_year.(Date.new(2026, 9, 1), Date.new(2026, 7, 1), 990_000), "retired in July, read in September"
    assert_nil coast_year.(Date.new(2026, 9, 1), Date.new(2026, 9, 1), 990_000), "retiring on the day it is read"
    assert_nil coast_year.(Date.new(2026, 3, 1), Date.new(2026, 11, 1), 930_000), "991,441 on the day"
    assert_equal 2026, coast_year.(Date.new(2026, 3, 1), Date.new(2026, 11, 1), 930_000, 20_000), "with 13,424 saved by then"
  end

  test "milestones need a birth year to give an age" do
    assert_raises(ArgumentError) do
      RetirementPlan::Milestones.new(
        values: [], as_of: AS_OF, current_assets: 100_000, fi_number: 300_000, expected_annual_return: BigDecimal("0.05"),
        inflation_rate: 0, retirement_on: Date.new(2046, 1, 1), birth_year: nil
      )
    end
  end

  test "a portfolio that could already coast is reached, with no year" do
    # 200,000 today against 300,000 / 1.05^20 = 113,066.84.
    m = find(milestones(current_assets: 200_000).all, "coast")

    assert_equal [ true, nil ], [ m.reached_already, m.year ]
  end

  test "a milestone the plan never reaches has no year and is not reached" do
    m = find(milestones(fi_number: 50_000_000).all, "fi_100")

    assert_equal [ nil, false ], [ m.year, m.reached_already ]
  end

  test "without a retirement year there is no Coast FI, and without an FI number there are no milestones" do
    assert_nil find(milestones(retirement_year: nil).all, "coast")
    assert_empty milestones(fi_number: nil).all
  end

  # The first year is an argument: two runs on different days, with no query
  # and no request, must give the same milestones. The second day is after
  # the 2046 retirement, where a clock read would drop Coast FI.
  test "the milestones read neither the clock, the database nor the current request" do
    Current.expects(:user).never
    Current.expects(:family).never

    runs = [ Date.new(2026, 3, 1), Date.new(2048, 9, 30) ].map do |today|
      travel_to(today) do
        figures = nil
        assert_queries_count(0) do
          figures = [ milestones.all, milestones(current_assets: 200_000).all, milestones(inflation_rate: BigDecimal("0.02")).all ]
        end
        figures
      end
    end

    assert_equal runs.first, runs.last
  end
end
