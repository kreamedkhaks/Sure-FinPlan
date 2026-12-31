require "test_helper"

class RetirementPlan::PurchaseScheduleTest < ActiveSupport::TestCase
  test "cash purchase changes the form of wealth and only costs reduce it" do
    schedule = purchase(loan: 0.to_d, closing_cost: 500, annual_cost: 1_200)
    worth = projection(schedule)
    assert_equal [ 0, 0 ], worth.beside_savings_in(2028, 6)
    assert_equal [ 24_000, 0 ], worth.beside_savings_in(2028, 7)
    assert_in_delta 74_900, worth.rows.first.savings, 0.01
    assert_in_delta 98_900, worth.rows.first.total, 0.01
  end

  test "a zero interest loan stops on sale and proceeds clear the remaining debt" do
    schedule = purchase(sell_on: Date.new(2029, 1, 1), selling_cost: 500)
    assert_equal 1_000, schedule.payment
    assert_equal 5_500, schedule.proceeds
    worth = projection(schedule)
    assert_equal [ 6_000, 18_000 ], worth.beside_savings_in(2028, 12)
    assert_equal [ 0, 0 ], worth.beside_savings_in(2029, 1)
    assert_in_delta 100_000, worth.rows.first.total, 0.01
    assert_in_delta 99_500, worth.rows.second.savings, 0.01
  end

  test "monthly amortization and payoff agree with the fixed payment" do
    schedule = purchase(apr: 6.to_d)
    assert_in_delta 1063.69, schedule.payment, 0.01
    assert_in_delta 24_120 - schedule.payment, schedule.balance(1), 0.01
    assert_equal 0, schedule.balance(24)
    assert_in_delta 100_000 - 24 * schedule.payment, projection(schedule).rows.third.savings, 0.01
  end

  test "selling an underwater vehicle charges the shortfall" do
    schedule = purchase(kind: "vehicle", growth: -60, sell_on: Date.new(2029, 7, 1))
    assert_in_delta(-2_400, schedule.proceeds, 0.01)
    worth = projection(schedule)
    assert_in_delta 24_000 * Math.sqrt(0.4), worth.rows.first.vehicles, 0.01
    assert_in_delta 85_600, worth.rows.second.total, 0.01
  end

  test "sale in a working year returns proceeds and stops ownership costs" do
    schedule = purchase(loan: 0.to_d, annual_cost: 1_200, sell_on: Date.new(2028, 10, 1))
    worth = projection(schedule, retirement_year: 2030)
    assert_in_delta 99_700, worth.rows.first.total, 0.01
    assert_in_delta 99_700, worth.rows.second.total, 0.01
    assert_equal 0, worth.rows.first.property
  end

  test "real balances deflate both the asset and the remaining loan" do
    schedule = purchase(growth: 5.to_d)
    worth = projection(schedule, inflation: 0.03.to_d)
    assert_in_delta 24_000 * Math.sqrt(1.05) / 1.03, worth.rows.first.property, 0.01
    assert_in_delta 18_000 / 1.03, worth.rows.first.debts, 0.01
  end

  private
    def purchase(**changes)
      RetirementPlan::PurchaseSchedule.new(kind: "home", price: 24_000.to_d, loan: 24_000.to_d, term: 2,
        apr: 0.to_d, growth: 0.to_d, annual_cost: 0, closing_cost: 0, selling_cost: 0,
        buy_on: Date.new(2028, 7, 1), sell_on: nil, **changes)
    end

    def projection(schedule, retirement_year: 2028, inflation: 0)
      simulation = RetirementPlan::Simulation.new(as_of: Date.new(2028, 1, 1), current_assets: 100_000,
        annual_contribution: 0, expected_annual_return: 0, inflation_rate: inflation, streams: schedule.streams,
        retirement_year: retirement_year, birth_year: 1960, end_age: 72)
      RetirementPlan::NetWorth.new(simulation: simulation, groups: [], purchases: [ schedule ])
    end
end
