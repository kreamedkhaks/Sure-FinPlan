require "test_helper"

class RetirementPlan::AccountPoolTest < ActiveSupport::TestCase
  test "accounts on one rate add up to the simulation, whatever the order" do
    simulation = RetirementPlan::Simulation.new(
      as_of: Date.new(2026, 9, 14), current_assets: 400_000, annual_contribution: 15_000, expected_annual_return: "0.07".to_d,
      inflation_rate: "0.03".to_d, birth_year: 1970, end_age: 95, retirement_year: 2034,
      streams: [ RetirementPlan::Simulation::Stream.new(kind: "expense", annual_amount: 45_000, seeded: true) ]
    )
    pool = pool_of(pot(:cash, :cash), pot(:brokerage, :taxable), pot(:ira, :retirement))
    balances = { cash: 50_000.to_d, brokerage: 150_000.to_d, ira: 200_000.to_d }

    simulation.rows.zip(simulation.yearly_flows).each_with_index do |(row, (contribution, withdrawal)), n|
      result = pool.advance(balances, year: row.year, withdrawal: withdrawal, savings: contribution, fraction: n.zero? ? simulation.first_year_fraction : 1)
      balances = result.balances

      assert_in_delta row.end_value, result.total, 0.0001
      assert_equal simulation.depletion_year == row.year, result.shortfall.positive? if simulation.depletion_year.nil? || row.year <= simulation.depletion_year
    end
  end

  test "each account grows at its own rate, and its fee comes off the grown balance" do
    result = pool_of(pot(:cash, :cash, growth_rate: "0.02".to_d), pot(:fund, :taxable, growth_rate: "0.10".to_d, fee_rate: "0.02".to_d))
      .advance({ cash: 1_000.to_d, fund: 50_000.to_d }, year: 2030)

    assert_equal 1_020, result.balances[:cash]
    assert_equal 53_900, result.balances[:fund]
    assert_equal [ 5_000, 1_100 ], [ result.growth[:fund], result.fees[:fund] ]
  end

  test "part of a year grows and charges for that part" do
    result = pool_of(pot(:fund, :taxable, growth_rate: "0.21".to_d, fee_rate: "0.19".to_d)).advance({ fund: 10_000.to_d }, year: 2030, fraction: "0.5".to_d)

    assert_in_delta 10_000 * 1.1 * 0.9, result.total, 0.0001
  end

  test "withdraws from cash, crypto, taxable, then retirement accounts" do
    pool = pool_of(pot(:ira, :retirement), pot(:fund, :taxable), pot(:coins, :crypto), pot(:cash, :cash))
    result = pool.advance({ ira: 100.to_d, fund: 100.to_d, coins: 100.to_d, cash: 100.to_d }, year: 2030, withdrawal: 250.to_d)

    assert_equal({ cash: 100, coins: 100, fund: 50 }, result.withdrawals)
    assert_equal 0, result.shortfall
  end

  test "money taken before its year costs the penalty on top, and only once nothing else is left" do
    pool = pool_of(pot(:ira, :retirement, access_year: 2045, penalty_rate: "0.1".to_d), pot(:hsa, :retirement, access_year: 2050, penalty_rate: "0.2".to_d), pot(:cash, :cash))
    balances = { ira: 9_000.to_d, hsa: 50_000.to_d, cash: 1_000.to_d }

    early = pool.advance(balances, year: 2044, withdrawal: 9_900.to_d)
    # 1,000 from cash, 8,100 of the IRA's 9,000, and 800 from the HSA at a fifth.
    assert_equal({ cash: 1_000, ira: 9_000, hsa: 1_000 }, early.withdrawals)
    assert_equal 1_100, early.penalty

    later = pool.advance(balances, year: 2045, withdrawal: 5_000.to_d)
    assert_equal({ cash: 1_000, ira: 4_000 }, later.withdrawals)
    assert_equal 0, later.penalty
  end

  test "what was paid into a Roth comes out first, without a penalty" do
    pool = pool_of(pot(:roth, :retirement, tax: :free, layered: true, access_year: 2045, penalty_rate: "0.1".to_d),
                   pot(:ira, :retirement, access_year: 2045, penalty_rate: "0.1".to_d))
    balances = { roth: 10_000.to_d, ira: 1_000.to_d }

    # 4,000 paid in, then the IRA's 1,000 at a tenth less, then growth.
    early = pool.advance(balances, year: 2044, withdrawal: 5_800.to_d, paid_in: { roth: 4_000.to_d }, savings: 0)
    assert_equal({ roth: 5_000, ira: 1_000 }, early.withdrawals)
    assert_equal({ roth: 100, ira: 100 }, early.penalties)
    assert_equal({ roth: 0 }, early.paid_in)

    partly = pool.advance(balances, year: 2044, withdrawal: 1_000.to_d, paid_in: { roth: 4_000.to_d })
    assert_equal [ 0, { roth: 3_000 } ], [ partly.penalty, partly.paid_in ]

    assert_equal({ ira: 1_000, roth: 4_800 }, pool.advance(balances, year: 2045, withdrawal: 5_800.to_d, paid_in: { roth: 4_000.to_d }).withdrawals)
  end

  test "savings put into a Roth can come out again" do
    pool = pool_of(pot(:roth, :retirement, layered: true, access_year: 2045, penalty_rate: "0.1".to_d))

    assert_equal({ roth: 700 }, pool.advance({ roth: 0.to_d }, year: 2030, savings: 700.to_d).paid_in)
  end

  test "a Roth that has lost money hands over no more than it holds" do
    pool = pool_of(pot(:roth, :retirement, layered: true, access_year: 2045, penalty_rate: "0.1".to_d))
    result = pool.advance({ roth: 1_000.to_d }, year: 2030, withdrawal: 2_000.to_d, paid_in: { roth: 5_000.to_d })

    assert_equal [ 1_000, 0, 1_000 ], [ result.withdrawals[:roth], result.penalty, result.shortfall ]
  end

  test "what has to come out pays for the year first, and the rest is reinvested" do
    pool = pool_of(pot(:cash, :cash, growth_rate: 0.to_d), pot(:ira, :retirement, growth_rate: 0.to_d, required_born: 1955))
    balances = { cash: 1_000.to_d, ira: 26_500.to_d }

    # 1,000 of the IRA's 26,500 at 73.
    covered = pool.advance(balances, year: 2028, withdrawal: 400.to_d)
    assert_equal [ { ira: 1_000 }, 600 ], [ covered.withdrawals, covered.reinvested ]
    assert_equal({ cash: 1_600, ira: 25_500 }, covered.balances)

    short = pool.advance(balances, year: 2028, withdrawal: 1_500.to_d)
    assert_equal [ { ira: 1_000, cash: 500 }, 0 ], [ short.withdrawals, short.reinvested ]

    assert_empty pool.advance(balances, year: 2027).withdrawals
    assert_equal 500, pool.advance(balances, year: 2028, fraction: 0.5.to_d).reinvested
  end

  test "what has to come out never goes back into a retirement account" do
    pots = [ pot(:roth, :retirement), pot(:fund, :taxable) ]
    pool = RetirementPlan::AccountPool.new(pots, savings_to: :roth)

    assert_equal [ :roth, :fund ], [ pool.savings_to, pool.reinvested_to ]
  end

  test "a locked account never pays for a shortfall, which says what it holds" do
    pool = pool_of(pot(:cash, :cash), pot(:ira, :retirement, access_year: 2045, locked: true))
    balances = { cash: 1_000.to_d, ira: 80_000.to_d }

    result = pool.advance(balances, year: 2044, withdrawal: 3_000.to_d)
    assert_equal [ 2_000, 80_000 ], [ result.shortfall, result.locked ]
    assert_equal 80_000 * "1.07".to_d, result.balances[:ira]

    assert_equal 0, pool.advance(balances, year: 2045, withdrawal: 3_000.to_d).shortfall
  end

  test "savings go to cash, or the account chosen, and a workplace plan's to a retirement account" do
    pots = [ pot(:ira, :retirement, growth_rate: 0), pot(:fund, :taxable, growth_rate: 0), pot(:cash, :cash, growth_rate: 0) ]
    balances = { ira: 0.to_d, fund: 0.to_d, cash: 0.to_d }

    result = pool_of(*pots).advance(balances, year: 2030, savings: 500, retirement_savings: 200)
    assert_equal({ ira: 200, fund: 0, cash: 500 }, result.balances)

    result = RetirementPlan::AccountPool.new(pots, savings_to: :fund).advance(balances, year: 2030, savings: 500)
    assert_equal 500, result.balances[:fund]

    result = pool_of(pots.last).advance({ cash: 0.to_d }, year: 2030, savings: 500, retirement_savings: 200)
    assert_equal 700, result.balances[:cash]
  end

  test "a steady account does not move with the markets, and floats stay floats" do
    result = pool_of(pot(:cash, :cash, growth_rate: 0.02, steady: true), pot(:fund, :taxable, growth_rate: 0.07))
      .advance({ cash: 1_000.0, fund: 1_000.0 }, year: 2030, fraction: 0.5, market: 0.8)

    assert_in_delta 1_000 * 1.02**0.5, result.balances[:cash], 1e-6
    assert_in_delta 1_000 * 1.07**0.5 * 0.8, result.balances[:fund], 1e-6
    assert_kind_of Float, result.total
  end

  private
    def pool_of(*pots)
      RetirementPlan::AccountPool.new(pots)
    end

    def pot(id, kind, growth_rate: "0.07".to_d, **options)
      RetirementPlan::AccountPool::Pot.new(id: id, kind: kind, growth_rate: growth_rate, **options)
    end
end
