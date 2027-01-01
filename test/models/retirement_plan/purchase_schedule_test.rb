require "test_helper"

class RetirementPlan::PurchaseScheduleTest < ActiveSupport::TestCase
  test "rental income can be enabled separately from the property type" do
    rent = { "usage" => "personal", "monthly_rent" => "800", "rent_enabled" => "1" }
    income = purchase(assumptions: rent).streams.find { |line| line.kind == "income" }
    assert_equal 9_600, income.annual_amount
    assert_not purchase(assumptions: rent.merge("rent_enabled" => "0")).streams.any? { |line| line.kind == "income" }
  end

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

  test "rental income, assessment caps and sale percentages follow holding dates" do
    schedule = purchase(growth: 10, loan: 0.to_d, sell_on: Date.new(2030, 7, 1), assumptions: {
      "market_value" => "30000", "maximum" => "34000", "property_tax" => "1", "assessment_cap" => "2",
      "insurance" => "1", "monthly_dues" => "50", "usage" => "rental", "monthly_rent" => "500", "broker_fee" => "5"
    })
    assert_in_delta 32_300, schedule.proceeds, 0.01
    assert_equal [ 600, 600, 636 ], schedule.streams.select { |line| line.kind == "expense" }.map(&:annual_amount)
    assert_equal 6_000, schedule.streams.find { |line| line.kind == "income" }.annual_amount
    assert_in_delta 117_864, projection(schedule).rows.last.total, 0.01
  end

  test "replacements scale costs and loans without overlapping the sold asset" do
    schedule = purchase(sell_on: Date.new(2030, 7, 1), assumptions: { "repeat_gap" => "0", "repeat_scale" => "10", "repeat_until" => "2032" })
    copies = schedule.instances(2040)
    assert_equal [ 2028, 2030, 2032 ], copies.map { |item| item.buy_on.year }
    assert_equal 26_400, copies.second.loan
    assert_equal schedule.sell_on, copies.second.buy_on
    assert_equal 1, schedule.instances(2029).size
  end

  test "an overridden payment ends with only the unpaid balance and interest" do
    schedule = purchase(assumptions: { "monthly_payment" => "5000" })
    assert_equal 5, schedule.payoff_months
    assert_equal 4000, schedule.balance(4)
    assert_equal 0, schedule.balance(5)
    assert_equal [ 60_000, 48_000 ], schedule.streams.map(&:annual_amount)
    assert_in_delta 100_000, projection(schedule).rows.last.total, 0.01
    interest = purchase(apr: 6.to_d, assumptions: { "monthly_payment" => "5000" })
    assert_in_delta 19_120, interest.balance(1), 0.01
    assert_equal 5, interest.payoff_months
    assert_in_delta interest.balance(4) * 1.005, interest.streams.last.annual_amount / 12, 0.01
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
