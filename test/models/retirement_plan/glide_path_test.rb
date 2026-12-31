require "test_helper"

class RetirementPlan::GlidePathTest < ActiveSupport::TestCase
  test "basic plans stay off and age anchors interpolate and hold outside the path" do
    assert_not RetirementPlan::GlidePath.new({}, birth_year: 1990).enabled?
    mix = path(middle_age: 50, middle_stocks: 60, middle_bonds: 30)
    assert mix.valid?
    assert_equal 0.8.to_d, mix.in_year(2020).stocks
    assert_equal 0.6.to_d, mix.in_year(2040).stocks
    assert_in_delta 2.0 / 3, mix.in_year(2035).stocks, 0.00001
    assert_equal 0.5.to_d, mix.in_year(2080).stocks
    assert_equal 0.1.to_d, mix.in_year(2080).cash
  end

  test "invalid mixes, incomplete points, inverted ages and nonnumeric rates fail" do
    [ { start_stocks: 95 }, { middle_age: 40 }, { end_age: 35 }, { cash_rate: "NaN" },
      { yield_rate: -1 }, { stock_growth: 100 }, { end_bonds: -1 } ].each do |values|
      assert_not path(**values).valid?, values.inspect
    end
  end

  test "interest, dividends and total return count each cash flow once" do
    mix = path(start_stocks: 50, start_bonds: 30, stock_growth: 6, dividend: 2, bond_growth: -1, yield_rate: 5, cash_rate: 3)
    holding = pot(mix)
    assert_equal [ 0.021.to_d, 0.01.to_d ], holding.income_rates(2025)
    assert_equal 0.058.to_d, holding.growth_in(2025)
    assert_equal [ 0, 0 ], holding.with(tax: :free).income_rates(2025)
    refute holding.plain?(holding.growth_in(2025), year: 2025)
    assert_equal 0.068.to_d, mix.shifted(0.01.to_d).in_year(2025).growth
  end

  test "the ledger and market replay rebalance each year and only stocks take market shocks" do
    mix = path(start_age: 35, end_age: 37, start_stocks: 100, start_bonds: 0, end_stocks: 0, end_bonds: 100,
      stock_growth: 8, dividend: 2, bond_growth: 0, yield_rate: 4)
    pool = RetirementPlan::AccountPool.new([ pot(mix) ])
    accounts = RetirementPlan::Simulation::Accounts.new(pool: pool, balances: { fund: 100_000.to_d })
    simulation = RetirementPlan::Simulation.new(as_of: Date.new(2025, 1, 1), current_assets: 100_000, annual_contribution: 0,
      expected_annual_return: 0.07.to_d, inflation_rate: 0, streams: [], retirement_year: 2025, birth_year: 1990, end_age: 37, accounts: accounts)
    expected = 100_000 * 1.1 * 1.07 * 1.04
    assert_in_delta expected, simulation.rows.last.end_value, 0.01
    replay = RetirementPlan::AccountReplay.new(simulation)
    assert_in_delta expected, replay.call([ 1.0, 1.0, 1.0 ], keep_values: true).last.last, 0.01
    assert_in_delta expected * 0.8 * 0.9, replay.call([ 0.8, 0.81, 0.6 ], keep_values: true).last.last, 0.01
  end

  test "year lookups leave the cache fingerprint stable while changes invalidate it" do
    mix = path
    key = pot(mix).to_h.to_json
    mix.in_year(2080)
    assert_equal key, pot(mix).to_h.to_json
    assert_not_equal key, pot(path(end_bonds: 30)).to_h.to_json
  end

  private
    def path(**values)
      RetirementPlan::GlidePath.new(values.merge(enabled: 1), birth_year: 1990)
    end

    def pot(mix)
      RetirementPlan::AccountPool::Pot.new(id: :fund, kind: :taxable, tax: :taxable, growth_rate: mix.in_year(2025).growth, glide_path: mix)
    end
end
