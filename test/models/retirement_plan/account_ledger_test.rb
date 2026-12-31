require "test_helper"

class RetirementPlan::AccountLedgerTest < ActiveSupport::TestCase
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

  test "a Roth's growth is income with a penalty before its age, and what was paid in is neither" do
    roth = pot("roth", :retirement, tax: :free, layered: true, access_year: 2030, penalty_rate: 0.1.to_d)
    simulation = simulate({ roth => 1_000_000 }, spending: 50_000, paid_in: { "roth" => 60_000.to_d })
    first, second, _, fourth = simulation.records

    assert_equal [ 50_000, 0, 0 ], first.sources.sole.then { |source| [ source.amount, source.income, source.penalty ] }
    assert_equal 0, first.bill.total
    source = second.sources.sole
    assert_in_delta source.amount - 10_000, source.income, 0.01
    assert_in_delta source.income / 10, source.penalty, 0.01
    assert_equal [ 50_000, 0, 0 ], fourth.sources.sole.then { |later| [ later.amount, later.income, later.penalty ] }
  end

  test "an account that opens partway through a year has a penalty until that month" do
    roth = pot("roth", :retirement, tax: :free, layered: true, access_year: 2028, access_month: 8, penalty_rate: 0.1.to_d)
    simulation = simulate({ roth => 1_000_000 }, spending: 48_000, paid_in: { "roth" => 58_000.to_d })
    source = simulation.records[1].sources.sole

    # 10,000 is left of what was paid in: seven months less that are early, and
    # hand over what the months of tax on them need as well.
    early = source.income
    assert_equal [ 0.583, 1 - 0.583 ], simulation.stretches[1].map { |stretch| stretch.share.round(3) }
    tax = simulation.records[1].bill.total
    assert_in_delta ((48_000 + tax) * 7 / 12 - 10_000) / 0.9, early, 0.05
    assert_in_delta early / 10, source.penalty, 0.01
    assert_equal 0, simulation.records[2].sources.sole.income
  end

  test "simulated markets that don't move give the same balances when an account opens mid-year" do
    ira = pot("ira", :retirement, tax: :deferred, growth_rate: 0.06.to_d, access_year: 2029, access_month: 5, penalty_rate: 0.1.to_d)
    locked = pot("locked", :retirement, tax: :deferred, growth_rate: 0.04.to_d, access_year: 2031, access_month: 11, locked: true)
    lines = [ RetirementPlan::Simulation::Stream.new(kind: "one_off", annual_amount: 8_000, start_year: 2028, start_month: 9, every_years: 3),
              RetirementPlan::Simulation::Stream.new(kind: "income", annual_amount: 90_000, start_year: 2029, start_month: 3, end_year: 2030, end_month: 8) ]
    simulation = simulate({ ira => 200_000, locked => 900_000, pot("cash", :cash, tax: :taxable) => 60_000 }, spending: 50_000, streams: lines, growth: 0.05.to_d)
    lasted, values = RetirementPlan::AccountReplay.new(simulation).call([ 1.0 ] * simulation.rows.size, keep_values: true)

    assert_equal simulation.depletion_year.nil?, lasted
    simulation.rows.zip(values) { |row, value| assert_in_delta row.end_value, value, 0.01 }
  end

  test "a line in two parts, one after the other, comes to what it does in one" do
    line = ->(**span) { RetirementPlan::Simulation::Stream.new(kind: "expense", annual_amount: 30_000, **span) }
    ends = ->(*lines) {
      simulate({ pot("401k", :retirement, tax: :deferred) => 1_500_000 }, spending: 20_000, streams: lines, growth: 0.05.to_d).rows.map(&:end_value)
    }

    parts = ends.(line.(end_year: 2031, end_month: 4), line.(start_year: 2031, start_month: 5))
    ends.(line.()).zip(parts) { |whole, split| assert_in_delta whole, split, 0.01 }
  end

  test "partners who file apart are each taxed on their own accounts" do
    apart = RetirementPlan::Taxes.new(birth_years: [ 1967, 1967 ])
    tax = ->(owner) { simulate({ pot("401k", :retirement, tax: :deferred, owner: owner) => 2_000_000 }, spending: 100_000, taxes: apart).taxes_in(2027).total }

    assert_equal tax.call(:you), tax.call(:partner)
    assert_operator tax.call(:both), :<, tax.call(:you)
  end

  test "what has to come out is taxed whether it is spent or not" do
    ira = pot("ira", :retirement, tax: :deferred, required_born: 1954)
    simulation = simulate({ pot("cash", :cash, tax: :taxable) => 100_000, ira => 2_650_000 }, spending: 20_000)
    record = simulation.records.first

    assert_equal 100_000, record.sources.sole.income
    assert_in_delta taxes.bill(2027, RetirementPlan::Taxes::Income.new(withdrawals: 100_000)).total, record.bill.total, 0.02
    assert_in_delta 80_000 - record.bill.total, record.accounts.reinvested, 0.02
    assert_in_delta 180_000 - record.bill.total, record.accounts.balances["cash"], 0.02
    row = simulation.rows.first
    assert_in_delta row.start_value - row.withdrawal, row.end_value, 0.02
    # Taxed once: it is no gain when it comes out of cash later.
    assert_equal 0, record.sources.sum(&:gain)
  end

  test "simulated markets that do not move take what has to come out as the projection does" do
    simulation = simulate({ pot("cash", :cash, tax: :taxable, interest_rate: 0.04.to_d) => 100_000, pot("ira", :retirement, tax: :deferred, required_born: 1954) => 900_000 },
                          spending: 60_000, growth: 0.04.to_d, as_of: Date.new(2027, 7, 2))
    lasted, values = RetirementPlan::AccountReplay.new(simulation).call([ 1.0 ] * simulation.rows.size, keep_values: true)

    assert_equal simulation.survives?, lasted
    simulation.rows.zip(values) { |row, value| assert_in_delta row.end_value.to_f, value, 0.05, row.year }
  end

  test "interest is taxed as income each year, and isn't a gain afterwards" do
    cash = pot("cash", :cash, tax: :taxable, interest_rate: 0.05.to_d)
    simulation = simulate({ cash => 2_000_000 }, spending: 50_000, growth: 0.05.to_d)

    owed = taxes.bill(2027, RetirementPlan::Taxes::Income.new(interest: 100_000)).total
    assert_operator owed, :>, 5_000
    assert_in_delta owed, simulation.taxes_in(2027).total, 0.02
    assert_in_delta 0, simulation.records.second.sources.sum(&:gain), 0.01
  end

  test "dividends are taxed like gains, and raise what an investment has cost" do
    paying, holding = [ 0.04, 0 ].map do |rate|
      simulate({ pot("broker", :taxable, tax: :taxable, dividend_rate: rate.to_d) => 5_000_000 }, spending: 50_000, growth: 0.04.to_d)
    end

    assert_operator paying.taxes_in(2027).total, :>, holding.taxes_in(2027).total
    assert_in_delta 0, paying.records.last.sources.sum(&:gain), 0.01
    assert_operator holding.records.last.sources.sum(&:gain), :>, 10_000
  end

  test "pay put into a workplace plan comes out taxed, and other savings do not" do
    treatment = RetirementPlan::Taxes::Treatment.new(kind: :pay, earner: 0, counted_share: 1.to_d, untaxed_share: 0.1.to_d)
    salary = RetirementPlan::Simulation::Stream.new(kind: "income", annual_amount: 100_000, end_year: 2036, treatment: treatment, contributions: [ RetirementPlan::Simulation::Contribution.new(own: 0.1.to_d) ])
    simulation = simulate({ pot("cash", :cash) => 0, pot("401k", :retirement, tax: :deferred) => 0 }, spending: 50_000, streams: [ salary ], retirement_year: 2037)

    assert_equal 10_000, simulation.workplace_savings.first
    assert_equal 0, simulation.taxes_in(2037).total
    assert_operator (2038..2057).sum { |year| simulation.taxes_in(year).federal }, :>, 0
  end

  test "a year's record says what each account gave and how it was taxed" do
    early = { access_year: 2040, penalty_rate: 0.1.to_d }
    simulation = simulate({ pot("cash", :cash, tax: :taxable) => 10_000, pot("broker", :taxable, tax: :taxable, basis_share: 0.5.to_d) => 20_000,
                            pot("401k", :retirement, tax: :deferred, **early) => 1_000_000 }, spending: 50_000)
    record = simulation.records.first
    cash, broker, deferred = record.sources

    assert_equal %w[cash broker 401k], record.sources.map(&:account_id)
    assert_equal [ 0, 0, 0 ], [ cash.income, cash.gain, cash.penalty ]
    assert_equal [ 0, 10_000, 0 ], [ broker.income, broker.gain, broker.penalty ]
    assert_in_delta deferred.amount, deferred.income, 0.01
    assert_in_delta deferred.amount / 10, deferred.penalty, 0.01

    assert_in_delta record.withdrawal, record.sources.sum { |source| source.amount - source.penalty }, 0.01
    assert_in_delta 50_000 + record.bill.total, record.withdrawal, 0.02
    assert_equal record.accounts.balances, simulation.records.second.opening
    income = RetirementPlan::Taxes::Income.new(withdrawals: record.sources.sum(&:income), gains: record.sources.sum(&:gain))
    assert_in_delta taxes.bill(2027, income).total, record.bill.total, 0.02
  end

  test "a plan that doesn't work tax out records its withdrawals without any" do
    simulation = simulate({ pot("cash", :cash) => 1_000_000 }, spending: 50_000, taxes: nil)
    source = simulation.records.first.sources.sole

    assert_equal [ 50_000, 0 ], [ source.amount, source.penalty ]
    assert_nil source.income
    assert_nil simulation.records.first.bill
  end

  # An income with a tax rate of its own has no treatment, and its workplace
  # savings go into the 401(k) all the same.
  test "pay taxed at its own rate still fills the workplace plan" do
    salary = RetirementPlan::Simulation::Stream.new(kind: "income", annual_amount: 100_000, end_year: 2036, contributions: [ RetirementPlan::Simulation::Contribution.new(own: 0.1.to_d) ])
    simulation = simulate({ pot("cash", :cash, tax: :taxable) => 0, pot("401k", :retirement, tax: :deferred) => 0 }, spending: 50_000, streams: [ salary ], retirement_year: 2037)

    assert_equal 10_000, simulation.records.first.workplace
    assert_equal({ "cash" => 40_000, "401k" => 10_000 }, simulation.records.first.accounts.balances)
    drawn = simulation.records.flat_map(&:sources).select { |source| source.account_id == "401k" }
    assert_in_delta drawn.sum(&:amount), drawn.sum(&:income), 0.01
    assert_operator drawn.sum(&:income), :>, 99_000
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

    def simulate(held, spending:, streams: [], as_of: Date.new(2027, 1, 1), retirement_year: 2027, growth: 0.to_d, taxes: self.taxes, paid_in: {})
      pots = held.keys.map { |pot| pot.with(growth_rate: growth) }
      balances = held.to_h { |pot, balance| [ pot.id, balance.to_d ] }
      living = RetirementPlan::Simulation::Stream.new(kind: "expense", annual_amount: spending)
      RetirementPlan::Simulation.new(
        as_of: as_of, current_assets: balances.values.sum, annual_contribution: 0, expected_annual_return: growth, inflation_rate: 0, streams: [ living, *streams ],
        retirement_year: retirement_year, birth_year: 1967, end_age: 90, taxes: taxes,
        accounts: RetirementPlan::Simulation::Accounts.new(pool: RetirementPlan::AccountPool.new(pots), balances: balances, paid_in: paid_in)
      )
    end
end
