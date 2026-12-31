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

    simulation.rows.zip(simulation.stretches) do |row, stretches|
      result = pool.advance(balances, year: row.year, stretches: stretches)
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
    # Charged a little each month, so on less than the whole year's growth.
    assert_equal 3_900, result.growth[:fund] - result.fees[:fund]
    assert_in_delta 1_053, result.fees[:fund], 1
  end

  test "part of a year grows and charges for that part" do
    result = pool_of(pot(:fund, :taxable, growth_rate: "0.21".to_d, fee_rate: "0.19".to_d)).advance({ fund: 10_000.to_d }, year: 2030, fraction: "0.5".to_d)

    assert_in_delta 10_000 * 1.1 * 0.9, result.total, 0.0001
  end

  test "withdraws from cash, crypto, taxable, then retirement accounts" do
    pool = pool_of(*{ ira: :retirement, fund: :taxable, coins: :crypto, cash: :cash }.map { |id, kind| pot(id, kind, growth_rate: 0) })
    result = pool.advance({ ira: 100.to_d, fund: 100.to_d, coins: 100.to_d, cash: 100.to_d }, year: 2030, withdrawal: 250.to_d)

    assert_equal({ cash: 100, coins: 100, fund: 50 }, result.withdrawals)
    assert_equal 0, result.shortfall
  end

  test "draws on types of money in the order given, with a penalty still last" do
    sources = %i[roth_paid_in tax_free taxable pretax cash crypto health]
    roth = pot(:roth, :retirement, tax: :free, layered: true, access_year: 2045, penalty_rate: "0.1".to_d)
    pots = [ pot(:cash, :cash), pot(:ira, :retirement, access_year: 2045, penalty_rate: "0.1".to_d), pot(:fund, :taxable), roth ]
    pool = RetirementPlan::AccountPool.new(pots, sources: sources)

    assert_equal %i[roth_paid_in taxable cash tax_free pretax], pool.draws_in(2044).map(&:source)
    assert_equal %i[roth fund ira cash], pool.order_in(2045).map(&:id)
    assert_equal pool.sources, pool.merged(pots.to_h { |each| [ each.id, 1.to_d ] }).first.sources
    assert_equal pool.sources, pool.with_return_step("0.01".to_d).sources
    assert_raises(ArgumentError) { RetirementPlan::AccountPool.new(pots, sources: %i[cash]) }
  end

  test "money taken before its year costs the penalty on top, and only once nothing else is left" do
    pool = pool_of(pot(:ira, :retirement, growth_rate: 0, access_year: 2045, penalty_rate: "0.1".to_d),
                   pot(:hsa, :retirement, growth_rate: 0, access_year: 2050, penalty_rate: "0.2".to_d), pot(:cash, :cash, growth_rate: 0))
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
    pool = pool_of(pot(:roth, :retirement, growth_rate: 0, tax: :free, layered: true, access_year: 2045, penalty_rate: "0.1".to_d),
                   pot(:ira, :retirement, growth_rate: 0, access_year: 2045, penalty_rate: "0.1".to_d))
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
    pool = pool_of(pot(:roth, :retirement, growth_rate: 0, layered: true, access_year: 2045, penalty_rate: "0.1".to_d))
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

  test "what is reinvested can go to another account than usual" do
    pool = pool_of(pot(:cash, :cash), pot(:brokerage, :taxable), pot(:ira, :retirement))
    assert_equal :cash, pool.reinvested_to

    moved = pool.with_reinvested_to(:brokerage)
    assert_equal :brokerage, moved.reinvested_to
    assert_equal :brokerage, moved.with_sources(RetirementPlan::AccountPool::SOURCES).with_return_step(0.01.to_d).reinvested_to
    assert_equal :brokerage, moved.merged({ cash: 1.to_d, brokerage: 1.to_d, ira: 1.to_d }).first.reinvested_to
    assert_equal :cash, moved.savings_to
  end

  test "a locked account never pays for a shortfall, which says what it holds" do
    pool = pool_of(pot(:cash, :cash, growth_rate: 0), pot(:ira, :retirement, access_year: 2045, locked: true))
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

  # 1,200 a month: cash lasts two months and part of the third, the Roth's
  # paid-in money some more, and then two accounts with a penalty, while a share
  # of the IRA comes out every month. Growth and fees differ all along.
  test "months worked out together come to what they do one at a time" do
    pots = [ pot(:cash, :cash, growth_rate: "0.03".to_d), pot(:fund, :taxable, growth_rate: "0.08".to_d, fee_rate: "0.01".to_d),
             pot(:roth, :retirement, growth_rate: "0.06".to_d, layered: true, access_year: 2045, penalty_rate: "0.1".to_d),
             pot(:ira, :retirement, growth_rate: "0.05".to_d, required_born: 1955) ]
    balances = { cash: 3_000.to_d, fund: 2_500.to_d, roth: 9_000.to_d, ira: 53_000.to_d }
    pool = pool_of(*pots)
    together = pool.advance(balances, year: 2028, withdrawal: 40_000.to_d, paid_in: { roth: 2_000.to_d })

    held = balances
    paid_in = { roth: 2_000.to_d }
    required = 53_000.to_d / 26.5.to_d / 12
    spent = 12.times.sum do
      month = month_by_hand(pool, held, 40_000.to_d / 12, required, paid_in)
      held = month[:held]
      month[:out]
    end

    held.each { |id, balance| assert_in_delta balance, together.balances[id], 0.0001, id }
    assert_in_delta spent, together.withdrawals.values.sum, 0.0001
  end

  test "money left in an account until its month keeps growing" do
    pool = pool_of(pot(:cash, :cash, growth_rate: 0), pot(:fund, :taxable, growth_rate: "0.12".to_d))
    result = pool.advance({ cash: 6_000.to_d, fund: 100_000.to_d }, year: 2030, withdrawal: 12_000.to_d)

    # Cash pays for six months, and the fund from July on.
    assert_equal({ cash: 6_000, fund: 6_000 }, result.withdrawals)
    expected = 6.times.reduce(100_000 * 1.12**0.5) { |held, _| (held - 1_000) * 1.12**(1 / 12.0) }
    assert_in_delta expected, result.balances[:fund], 0.001
  end

  private
    # One month of the pool's rules, spelled out.
    def month_by_hand(pool, held, needed, required, paid_in)
      held = held.merge(ira: held[:ira] - required)
      out = required
      needed -= required
      pool.draws_in(2028).each do |draw|
        id = draw.pot.id
        available = draw.paid_in ? [ held[id], paid_in[id] ].min : held[id]
        taken = [ available, needed / draw.kept ].min
        held = held.merge(id => held[id] - taken)
        paid_in[id] -= taken if draw.paid_in
        needed -= taken * draw.kept
        out += taken
      end
      grown = pool.pots.to_h { |pot| [ pot.id, held[pot.id] * ((1 + pot.growth_rate) * (1 - pot.fee_rate)).to_f**(1 / 12.0) ] }
      { held: grown, out: out }
    end

    def pool_of(*pots)
      RetirementPlan::AccountPool.new(pots)
    end

    def pot(id, kind, growth_rate: "0.07".to_d, **options)
      RetirementPlan::AccountPool::Pot.new(id: id, kind: kind, growth_rate: growth_rate, **options)
    end
end
