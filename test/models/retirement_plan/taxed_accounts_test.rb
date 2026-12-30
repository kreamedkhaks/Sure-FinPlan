require "test_helper"

class RetirementPlan::TaxedAccountsTest < ActiveSupport::TestCase
  Pot = RetirementPlan::AccountPool::Pot

  test "tax goes by the account a year draws on" do
    simulation = simulate({ pot("cash", :cash) => 100_000, pot("401k", :retirement, tax: :deferred) => 900_000 }, spending: 50_000)

    # Two years of cash, taxed already, and then the 401(k).
    assert_equal [ 0, 0 ], [ 2027, 2028 ].map { |year| simulation.taxes_in(year).total }
    assert_equal [ 50_000, 50_000 ], simulation.yearly_flows.first(2).map(&:last)
    tax = simulation.taxes_in(2029).total
    assert_operator tax, :>, 2_000
    assert_in_delta 50_000 + tax, simulation.yearly_flows[2].last, 0.02
  end

  test "a tax-free account is drawn on after a deferred one, and brings no tax" do
    simulation = simulate({ pot("roth", :retirement, tax: :free) => 500_000, pot("401k", :retirement, tax: :deferred) => 100_000 }, spending: 40_000)

    assert_operator simulation.taxes_in(2027).total, :>, 0
    assert_equal 0, simulation.taxes_in(2032).total
    assert_equal 40_000, simulation.yearly_flows[5].last
  end

  test "only the gain on a taxable account is taxed" do
    gains = ->(basis_share) { simulate({ pot("broker", :taxable, tax: :taxable, basis_share: basis_share) => 2_000_000 }, spending: 200_000).taxes_in(2027).total }

    assert_equal 0, gains.call(1)
    assert_operator gains.call(0.5), :>, 1_000
    assert_operator gains.call(0), :>, gains.call(0.5)
  end

  test "what a penalty takes is taxed as well" do
    early = { access_year: 2040, penalty_rate: 0.1.to_d }
    simulation = simulate({ pot("401k", :retirement, tax: :deferred, **early) => 1_000_000 }, spending: 50_000)
    row = simulation.rows.first

    tax = simulation.taxes_in(2027).total
    assert_in_delta 50_000 + tax, row.withdrawal * 0.9.to_d, 0.02
    assert_in_delta taxes.bill(2027, RetirementPlan::Taxes::Income.new(withdrawals: row.withdrawal)).total, tax, 1
  end

  test "pay put into a workplace plan comes out taxed, and other savings do not" do
    treatment = RetirementPlan::Taxes::Treatment.new(kind: :pay, earner: 0, counted_share: 1.to_d, untaxed_share: 0.1.to_d)
    salary = RetirementPlan::Simulation::Stream.new(kind: "income", annual_amount: 100_000, end_year: 2036, treatment: treatment, workplace_share: 0.1.to_d)
    simulation = simulate({ pot("cash", :cash) => 0, pot("401k", :retirement, tax: :deferred) => 0 }, spending: 50_000, streams: [ salary ], retirement_year: 2037)

    assert_equal 10_000, simulation.workplace_savings.first
    assert_equal 0, simulation.taxes_in(2037).total
    assert_operator (2038..2057).sum { |year| simulation.taxes_in(year).federal }, :>, 0
  end

  test "the years add up to what the accounts themselves give" do
    simulation = simulate({ pot("cash", :cash) => 50_000, pot("broker", :taxable, tax: :taxable, basis_share: 0.5.to_d, fee_rate: 0.01.to_d) => 400_000,
                            pot("401k", :retirement, tax: :deferred) => 400_000 }, spending: 45_000, as_of: Date.new(2027, 7, 2), growth: 0.05.to_d)
    detail = RetirementPlan::AccountProjection.new(simulation: simulation, pool: simulation.accounts.pool, balances: simulation.accounts.balances)

    simulation.rows.zip(detail.rows) { |row, by_account| assert_in_delta row.end_value, by_account.end_value, 0.01, row.year }
  end

  private
    def pot(id, kind, **options)
      Pot.new(id: id, kind: kind, growth_rate: 0.to_d, **options)
    end

    def taxes
      @taxes ||= RetirementPlan::Taxes.new(birth_years: [ 1967 ])
    end

    def simulate(held, spending:, streams: [], as_of: Date.new(2027, 1, 1), retirement_year: 2027, growth: 0.to_d)
      pots = held.keys.map { |pot| pot.with(growth_rate: growth) }
      balances = held.to_h { |pot, balance| [ pot.id, balance.to_d ] }
      living = RetirementPlan::Simulation::Stream.new(kind: "expense", annual_amount: spending)
      RetirementPlan::Simulation.new(
        as_of: as_of, current_assets: balances.values.sum, annual_contribution: 0, expected_annual_return: growth, inflation_rate: 0, streams: [ living, *streams ],
        retirement_year: retirement_year, birth_year: 1967, end_age: 90, taxes: taxes,
        accounts: RetirementPlan::Simulation::Accounts.new(pool: RetirementPlan::AccountPool.new(pots), balances: balances)
      )
    end
end
