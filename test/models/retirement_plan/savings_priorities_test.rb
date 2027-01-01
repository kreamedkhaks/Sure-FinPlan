require "test_helper"

class RetirementPlan::SavingsPrioritiesTest < ActiveSupport::TestCase
  setup do
    @cash = pot(:cash, :cash)
    @deposit = pot(:deposit, :cash)
    @fund = pot(:fund, :taxable)
    @pool = RetirementPlan::AccountPool.new([ @cash, @deposit, @fund ], savings_to: :fund,
      targets: [ [ :cash, 500 ], [ :deposit, 1_000 ] ])
    @opening = { cash: 200.to_d, deposit: 300.to_d, fund: 0.to_d }
  end

  test "savings fill targets in order before going to the remainder account" do
    partial = @pool.advance(@opening, year: 2030, savings: 600)
    assert_equal({ cash: 500, deposit: 600, fund: 0 }, partial.balances)
    assert_equal({ cash: 300, deposit: 300 }, partial.saved)
    full = @pool.advance(@opening, year: 2030, savings: 1_200)
    assert_equal({ cash: 500, deposit: 1_000, fund: 200 }, full.balances)
    assert_equal 1_200, full.saved.values.sum
  end

  test "withdrawals can use reserves and the next lump sum replenishes them without sweeping excess" do
    opening = { cash: 500.to_d, deposit: 1_500.to_d, fund: 0.to_d }
    spent = @pool.advance(opening, year: 2030, withdrawal: 300)
    refilled = @pool.advance(spent.balances, year: 2031, stretches: [ RetirementPlan::Stretch.new(received: 700) ])
    assert_equal({ cash: 500, deposit: 1_500, fund: 400 }, refilled.balances)
    assert_equal({ cash: 300, fund: 400 }, refilled.saved)
  end

  test "ineligible or deleted targets are skipped and payroll deposits stay separate" do
    ira = pot(:ira, :retirement)
    pool = RetirementPlan::AccountPool.new([ @cash, @fund, ira ], savings_to: :fund, targets: [ [ :gone, 100 ], [ :ira, 500 ], [ :cash, 300 ] ])
    result = pool.advance({ cash: 0, fund: 0, ira: 0 }, year: 2030, savings: 480, retirement_savings: 120)
    assert_equal({ cash: 300, fund: 180, ira: 120 }, result.balances)
    assert_equal 480, result.saved.values.sum
  end

  test "simulated markets agree with the ledger through partial fills and a one-time receipt" do
    pool = @pool.with_return_step(0.05.to_d).with_sources(@pool.sources).with_reinvested_to(:cash)
    assert_equal @pool.targets, pool.targets
    accounts = RetirementPlan::Simulation::Accounts.new(pool: pool, balances: @opening)
    income = RetirementPlan::Simulation::Stream.new(kind: :one_off_income, annual_amount: 350, start_year: 2030, start_month: 5)
    simulation = RetirementPlan::Simulation.new(as_of: Date.new(2030, 1, 1), current_assets: 500, annual_contribution: 1_200,
      expected_annual_return: 0.05.to_d, inflation_rate: 0, streams: [ income ], retirement_year: 2032, birth_year: 1970, end_age: 64, accounts: accounts)
    replay = RetirementPlan::AccountReplay.new(simulation)
    lasted, values = replay.call(Array.new(simulation.rows.size, 1.0), keep_values: true)
    assert lasted
    simulation.rows.zip(values) { |row, value| assert_in_delta row.end_value, value, 0.01 }
  end

  test "only the amount actually saved to a deferred account becomes deferred income" do
    ira = pot(:ira, :retirement).with(tax: :deferred)
    pool = RetirementPlan::AccountPool.new([ @cash.with(tax: :taxable), ira ], savings_to: :ira, targets: [ [ :cash, 500 ] ])
    accounts = RetirementPlan::Simulation::Accounts.new(pool: pool, balances: { cash: 0.to_d, ira: 0.to_d })
    simulation = RetirementPlan::Simulation.new(as_of: Date.new(2030, 1, 1), current_assets: 0, annual_contribution: 1_200,
      expected_annual_return: 0, inflation_rate: 0, streams: [], retirement_year: 2031, birth_year: 1970, end_age: 62,
      taxes: RetirementPlan::Taxes.new(birth_years: [ 1970 ]), accounts: accounts)
    assert_in_delta 700, simulation.untaxed_at_end.fetch(:income), 0.01
  end

  test "a falling balance is topped up after growth in every month" do
    pool = RetirementPlan::AccountPool.new([ @cash.with(growth_rate: -0.12.to_d), @fund ], savings_to: :fund, targets: [ [ :cash, 500 ] ])
    result = pool.advance({ cash: 500, fund: 0 }, year: 2030, savings: 1_200)
    assert_in_delta 500, result.balances[:cash], 0.01
    assert_in_delta 1_200 - 12 * 500 * (1 - 0.88**(1.0 / 12)), result.balances[:fund], 0.01
  end

  private
    def pot(id, kind)
      RetirementPlan::AccountPool::Pot.new(id: id, kind: kind, growth_rate: 0.to_d, steady: kind == :cash)
    end
end
