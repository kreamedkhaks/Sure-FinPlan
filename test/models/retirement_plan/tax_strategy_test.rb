require "test_helper"

class RetirementPlan::TaxStrategyTest < ActiveSupport::TestCase
  Pot = RetirementPlan::AccountPool::Pot
  Strategy = RetirementPlan::TaxStrategy
  FEDERAL = RetirementPlan::Taxes::Tables::FEDERAL

  test "room is what fills a bracket, with the deduction on top" do
    single = FEDERAL[:single]
    top = single[:brackets][2].last + single[:deduction]

    assert_in_delta top, taxes.room(2027, income, bracket: 12), 0.01
    assert_in_delta top - 30_000, taxes.room(2027, income(withdrawals: 30_000), bracket: 12), 0.01
    assert_in_delta top - 5_000, taxes.room(2027, income(gains: 80_000, interest: 5_000), bracket: 12), 0.01
    assert_equal 0, taxes.room(2027, income(withdrawals: 200_000), bracket: 12)
    assert_equal Float::INFINITY, taxes.room(2027, income, bracket: 37)
  end

  test "room for untaxed gains is what other income leaves of their 0% bracket" do
    single = FEDERAL[:single]
    top = single[:gains][1].last + single[:deduction]

    assert_in_delta top - 30_000, taxes.gains_room(2027, income(withdrawals: 10_000, gains: 20_000), bracket: 0), 0.01
    assert_equal 0, taxes.gains_room(2027, income(gains: 200_000), bracket: 0)
  end

  test "a limit on gains converts up to where they would be taxed, and no further" do
    brokerage = pot("brokerage", kind: :taxable, tax: :taxable, basis_share: 0.2.to_d)
    held = { brokerage => 800_000, pot("ira", tax: :deferred) => 600_000, pot("roth", tax: :free) => 0 }
    plain, limited = [ nil, 0 ].map { |limit| simulate(Strategy.new(bracket: 22, convert: true, gains_bracket: limit), held: held, spending: 40_000) }
    gains = ->(simulation) { simulation.tax_year(2027).returns.sole.gains_bands.to_h { |band| [ band.rate, band.amount.round ] } }

    assert_operator gains.(plain).fetch(15), :>, 0
    assert_equal 0, gains.(limited).except(0).values.sum
    assert_operator limited.records.first.converted.fetch("ira"), :<, plain.records.first.converted.fetch("ira")
    assert_operator limited.records.first.converted.fetch("ira"), :>, 0
  end

  test "room allows for the Social Security that more income brings into tax" do
    benefits = RetirementPlan::Taxes::Income.new(people: [ RetirementPlan::Taxes::Person.new(social_security: 40_000) ])
    room = taxes.room(2040, benefits, bracket: 12)
    marginal = ->(amount) { taxes.bill(2040, benefits.drawing(RetirementPlan::Taxes::Drawn.of(:you, income: amount + 100.0))).federal - taxes.bill(2040, benefits.drawing(RetirementPlan::Taxes::Drawn.of(:you, income: amount))).federal }

    assert_operator room, :<, taxes.room(2040, income, bracket: 12)
    assert_operator marginal.call(room - 200), :<, 23
    assert_operator marginal.call(room + 10), :>, 40
  end

  test "partners who file apart each have their own bracket" do
    apart = RetirementPlan::Taxes.new(birth_years: [ 1965, 1965 ])
    working = RetirementPlan::Taxes::Income.new(people: [ RetirementPlan::Taxes::Person.new(pay: 150_000), RetirementPlan::Taxes::Person.new ])

    assert_equal 0, apart.room(2027, working, bracket: 12, partner_share: 0)
    assert_in_delta taxes.room(2027, income, bracket: 12), apart.room(2027, working, bracket: 12, partner_share: 1), 0.01
  end

  test "converting fills the bracket each year, and the tax on it is paid out of the plan" do
    plain = simulate
    converting = simulate(Strategy.new(bracket: 12, convert: true))
    first = converting.records.first

    # What was needed came out of cash, so all of the bracket is room.
    assert_in_delta taxes.room(2027, income, bracket: 12), first.converted.fetch("ira"), 1
    assert_operator converting.taxes_in(2027).total, :>, plain.taxes_in(2027).total
    assert_equal first.accounts.balances.fetch("roth"), 100_000 + first.converted.fetch("ira")
    assert_equal first.accounts.balances.values.sum, converting.rows.first.end_value
    assert_operator converting.untaxed_at_end.fetch(:income), :<, plain.untaxed_at_end.fetch(:income)
  end

  test "a month's end is read with the year's strategy, and what is converted moves in December" do
    converting = simulate(Strategy.new(bracket: 12, convert: true))
    projection = RetirementPlan::AccountProjection.new(simulation: converting, pool: converting.accounts.pool, balances: converting.accounts.balances)
    row = projection.rows.second

    assert_in_delta projection.real_balance(row, "roth"), projection.real_balance_in(row.year, 12, "roth"), 1e-6
    assert_operator projection.real_balance_in(row.year, 12, "roth") - projection.real_balance_in(row.year, 11, "roth"), :>, 10_000
  end

  # The accounts grow apart, so what a year comes to depends on which paid.
  test "a year's months add up to it under a strategy" do
    held = { pot("ira", tax: :deferred, growth_rate: "0.08".to_d) => 2_000_000, pot("roth", tax: :free) => 500_000 }
    sim = simulate(Strategy.new(bracket: 12, shield: true, convert: true), held: held, spending: 90_000)

    sim.rows.each do |row|
      months = sim.months_in(row.year)
      assert_in_delta row.growth, months.sum(&:growth), 0.001
      assert_in_delta row.end_value, months.last.end_value, 0.001
      assert_in_delta row.end_value_real, sim.real_value_in(row.year, 12), 0.001
    end
  end

  test "conversions keep to their years and their cap" do
    records = simulate(Strategy.new(bracket: 22, convert: true, converting: (2028..2030), conversion_cap: 10_000, base_year: 2027, inflation_rate: 0.02.to_d)).records

    assert_equal [ 2028, 2029, 2030 ], records.reject { |record| record.converted.empty? }.map(&:year)
    assert_equal [ 10_200, 10_404 ], records[1, 2].map { |record| record.converted.values.sum }
  end

  test "conversions and harvests draw on the chosen accounts only, and on all when none of those is left" do
    brokerages = %w[old new].map { |id| pot(id, kind: :taxable, tax: :taxable, basis_share: 0.5.to_d) }
    held = { pot("cash", kind: :cash, tax: :taxable) => 800_000, pot("ira", tax: :deferred) => 30_000, pot("401k", tax: :deferred) => 300_000, pot("roth", tax: :free) => 0, **brokerages.index_with(20_000) }
    first = ->(**settings) { simulate(Strategy.new(bracket: 22, **settings), held: held).records.first }

    assert_equal %w[ira 401k], first.(convert: true).converted.keys
    assert_equal %w[401k], first.(convert: true, converting_from: [ "401k" ]).converted.keys
    assert_equal first.(convert: true).converted, first.(convert: true, converting_from: [ "closed" ]).converted
    assert_equal [ %w[old new], %w[new] ], [ first.(harvest: true), first.(harvest: true, harvesting_from: [ "new" ]) ].map { |record| record.harvested.keys }
  end

  test "shielding takes tax-free money once pre-tax money reaches the bracket, and pre-tax money when that is gone" do
    held = { pot("ira", tax: :deferred) => 2_000_000, pot("roth", tax: :free) => 100_000 }
    plain = simulate(held: held, spending: 90_000)
    shielded = simulate(Strategy.new(bracket: 12, shield: true), held: held, spending: 90_000)
    room = taxes.room(2027, income, bracket: 12)

    assert_operator plain.records.first.accounts.withdrawals.fetch("ira"), :>, room
    first = shielded.records.first.accounts
    assert_in_delta room, first.withdrawals.fetch("ira"), 1
    assert_operator first.withdrawals.fetch("roth"), :>, 0
    assert_operator shielded.taxes_in(2027).total, :<, plain.taxes_in(2027).total
    assert_equal 0, shielded.records.sum { |record| record.accounts.shortfall }
    assert_operator shielded.records.last.accounts.withdrawals.fetch("ira"), :>, shielded.records.last.accounts.withdrawals.fetch("roth", 0)
  end

  test "says which years pre-tax money comes out past the limit" do
    held = { pot("ira", tax: :deferred, required_born: 1954) => 2_000_000, pot("roth", tax: :free) => 300_000 }
    over = ->(**strategy) { simulate((Strategy.new(**strategy) if strategy.any?), held: held).records.select(&:over_limit).map(&:year) }

    assert_empty over.()
    assert_includes over.(bracket: 10, shield: true), 2027, "has to come out"
    assert_empty over.(bracket: 24, shield: true, convert: true), "filled to the top is not past it"
    assert_empty over.(bracket: 10, convert: true), "holds no withdrawals back"
  end

  test "a one-off partway through a year shares the bracket with its months" do
    pool = RetirementPlan::AccountPool.new([ pot("ira", tax: :deferred), pot("roth", tax: :free) ])
    stretches = [ RetirementPlan::Stretch.new(share: "0.5".to_d, withdrawal: 12_000), RetirementPlan::Stretch.new(share: "0.5".to_d, withdrawal: 12_000, one_off: 50_000, month: 7) ]
    passed = pool.advance({ "ira" => 500_000.to_d, "roth" => 500_000.to_d }, year: 2027, stretches: stretches, allowance: 40_000)

    # Twelve thousand by June, the rest of it in July, and none after that.
    assert_equal({ "ira" => 40_000, "roth" => 34_000 }, passed.withdrawals)
  end

  test "a conversion opens after five years" do
    early = { access_year: 2045, penalty_rate: 0.1.to_d }
    held = { pot("cash", kind: :cash, tax: :taxable) => 150_000, pot("ira", tax: :deferred, **early) => 500_000, pot("roth", tax: :free, layered: true, **early) => 0 }
    records = simulate(Strategy.new(bracket: 10, convert: true, converting: (nil..2027)), held: held, spending: 20_000).records
    converted = records.first.converted.fetch("ira")

    assert_equal 0, records[4].paid_in.fetch("roth", 0)
    assert_equal converted, records[5].paid_in.fetch("roth")
  end

  test "a strategy fills up to whichever income it aims for" do
    room = ->(**target) { Strategy.new(convert: true, base_year: 2027, **target).room(2027, income, taxes: taxes, health: health) }
    deduction = FEDERAL[:single][:deduction]
    costs = RetirementPlan::HealthCosts

    assert_in_delta taxes.room(2027, income, bracket: 22), room.call(bracket: 22), 0.01
    assert_in_delta 60_000 + deduction, room.call(target: :income, income_target: 60_000), 0.01
    assert_in_delta costs::MEDICARE[:surcharges][1].first, room.call(target: :surcharge, surcharge_tier: 1), 0.01
    assert_in_delta costs::MARKETPLACE[:poverty][:usual].first * 4, room.call(target: :subsidy, subsidy_limit: 400), 0.01
  end

  test "a target of income grows with inflation" do
    strategy = Strategy.new(target: :income, income_target: 60_000, convert: true, base_year: 2027, inflation_rate: 0.02.to_d)
    growing = RetirementPlan::Taxes.new(birth_years: [ 1980 ], inflation_rate: 0.02)

    assert_in_delta strategy.room(2027, income, taxes: growing, health: nil) * 1.02, strategy.room(2028, income, taxes: growing, health: nil), 0.02
  end

  test "limits lower the target, and the lowest counts" do
    room = ->(**limits) { Strategy.new(bracket: 35, convert: true, **limits).room(2027, income, taxes: taxes, health: health) }
    gains_top = FEDERAL[:single][:gains][1].last + FEDERAL[:single][:deduction]

    assert_in_delta 200_000, room.call(avoid_investment_tax: true), 0.01
    assert_in_delta gains_top, room.call(gains_bracket: 0), 0.01
    assert_in_delta gains_top, room.call(gains_bracket: 0, avoid_investment_tax: true), 0.01
    assert_operator room.call(gains_bracket: 15), :>, 400_000
    assert_operator room.call, :>, room.call(avoid_investment_tax: true)
    assert_equal room.call, room.call(surcharge_tier: 0, subsidy_limit: 400), "insurance the plan doesn't have sets no limit"
  end

  test "harvesting takes gains up to the target without selling anything, and they aren't taxed again" do
    held = { pot("cash", kind: :cash, tax: :taxable) => 300_000, pot("brokerage", kind: :taxable, tax: :taxable, basis_share: "0.4".to_d) => 500_000 }
    plain = simulate(held: held)
    harvesting = simulate(Strategy.new(bracket: 12, gains_bracket: 0, harvest: true), held: held)
    first = harvesting.records.first

    assert_in_delta taxes.gains_room(2027, income, bracket: 0, as: :gain), first.harvested.fetch("brokerage"), 1
    assert_equal plain.records.first.accounts.balances, first.accounts.balances
    assert_equal 0, harvesting.taxes_in(2027).federal
    assert_in_delta 300_000, harvesting.records.sum { |record| record.harvested.values.sum }, 1
    assert_in_delta 0, harvesting.untaxed_at_end.fetch(:gain), 1
    assert_operator plain.untaxed_at_end.fetch(:gain), :>, 100_000
  end

  test "harvesting keeps to its years and its cap, and to what conversions leave of the target" do
    held = { pot("cash", kind: :cash, tax: :taxable) => 300_000, pot("brokerage", kind: :taxable, tax: :taxable, basis_share: "0.4".to_d) => 500_000, pot("ira", tax: :deferred) => 30_000, pot("roth", tax: :free) => 0 }
    capped = simulate(Strategy.new(bracket: 12, harvest: true, harvesting: (2028..2029), harvest_cap: 10_000, base_year: 2027), held: held).records
    both = simulate(Strategy.new(bracket: 12, convert: true, harvest: true), held: held).records.first

    assert_equal({ 2028 => 10_000, 2029 => 10_000 }, capped.reject { |record| record.harvested.empty? }.to_h { |record| [ record.year, record.harvested.values.sum ] })
    assert_equal 30_000, both.converted.values.sum
    assert_in_delta taxes.room(2027, income(withdrawals: 30_000), bracket: 12, as: :gain), both.harvested.values.sum, 1
  end

  test "a gains limit for harvesting alone leaves conversions as they are" do
    held = { pot("cash", kind: :cash, tax: :taxable) => 300_000, pot("brokerage", kind: :taxable, tax: :taxable, basis_share: "0.4".to_d) => 500_000, pot("ira", tax: :deferred) => 15_000, pot("roth", tax: :free) => 0 }
    convert = { bracket: 22, convert: true, harvest: true }
    plain, own, shared, lower = [ {}, { harvest_gains_bracket: 0 }, { gains_bracket: 0 }, { gains_bracket: 0, harvest_gains_bracket: 15 } ].map do |limits|
      simulate(Strategy.new(**convert, **limits), held: held).records.first
    end

    assert_equal plain.converted, own.converted
    assert_operator own.harvested.values.sum, :<, plain.harvested.values.sum
    assert_in_delta taxes.gains_room(2027, income(withdrawals: 15_000), bracket: 0, as: :gain), own.harvested.values.sum, 1
    assert_equal shared.harvested, lower.harvested, "the lower limit counts"

    room = ->(**limits) { Strategy.new(bracket: 24, **limits).room(2027, income, taxes: taxes, health: nil) }
    assert_equal room.call, room.call(harvest_gains_bracket: 0)
    assert_operator room.call(gains_bracket: 0), :<, room.call
  end

  test "a strategy does nothing outside its own years" do
    held = { pot("ira", tax: :deferred) => 1_000_000, pot("brokerage", kind: :taxable, tax: :taxable, basis_share: "0.4".to_d) => 500_000, pot("roth", tax: :free) => 500_000 }
    records = simulate(Strategy.new(bracket: 10, convert: true, shield: true, harvest: true, years: (2029..2030)), held: held, spending: 90_000).records
    active, idle = records.partition { |record| record.year.in?(2029..2030) }

    assert idle.all? { |record| record.converted.empty? && record.harvested.empty? && record.shielded.zero? && record.allowance.nil? }
    assert active.all?(&:allowance)
  end

  test "aiming for a Medicare surcharge starts with the first income Medicare looks at" do
    held = { pot("ira", tax: :deferred) => 2_000_000, pot("roth", tax: :free) => 500_000 }
    strategy = Strategy.new(target: :surcharge, surcharge_tier: 0, convert: true, shield: true)
    records = simulate(strategy, held: held, spending: 90_000, health: health).records
    before, after = records.partition { |record| record.year < 2028 }

    assert_equal [ 2027 ], before.map(&:year), "turns 63 in 2028"
    assert before.all? { |record| record.converted.empty? && record.allowance.nil? && !record.over_limit }
    assert after.first(5).all? { |record| record.converted.values.sum.positive? && record.allowance }
    assert_operator simulate(Strategy.new(bracket: 12, surcharge_tier: 0, convert: true), held: held, health: health).records.first.converted.values.sum, :>, 0, "a bracket counts in every year"
  end

  test "the older of a couple is the one Medicare looks at first" do
    costs = RetirementPlan::HealthCosts.new(taxes: RetirementPlan::Taxes.new(birth_years: [ 1980, 1965 ], joint: true))

    assert_equal [ false, true ], [ 2027, 2028 ].map { |year| costs.surcharge_ahead?(year) }
  end

  test "says what shielding kept in pre-tax accounts" do
    held = { pot("ira", tax: :deferred) => 2_000_000, pot("roth", tax: :free) => 500_000 }
    plain = simulate(held: held, spending: 90_000).records.first
    shielded = simulate(Strategy.new(bracket: 12, shield: true), held: held, spending: 90_000).records.first

    assert_equal 0, plain.shielded
    assert_in_delta shielded.withdrawal - shielded.accounts.withdrawals.fetch("ira"), shielded.shielded, 1
  end

  test "a path has what moves by account, and splits each year's income by kind and by bracket" do
    brokerage = pot("brokerage", kind: :taxable, tax: :taxable, basis_share: 0.5.to_d)
    held = { pot("cash", kind: :cash, tax: :taxable) => 800_000, pot("ira", tax: :deferred) => 200_000, pot("roth", tax: :free) => 0, brokerage => 400_000 }
    simulation = simulate(Strategy.new(bracket: 12, convert: true, harvest: true), held: held)
    path = RetirementPlan::StrategyPath.new(simulation: simulation, net_worth: Struct.new(:rows).new([]), terms: nil)

    assert_equal [ "ira" ], path.moved_by_account("converts").keys
    assert_in_delta path.figure("conversions"), path.moved_by_account("converts").fetch("ira").values.sum, 0.01
    assert_equal [ "brokerage" ], path.moved_by_account("harvests").keys
    assert_empty path.moved_by_account("shields")

    simulation.rows.map(&:year).each do |year|
      assert_in_delta simulation.taxed_in(year).fetch(:total), path.income_by_kind.values.sum { |amounts| amounts.fetch(year) }, 0.1
      assert_in_delta simulation.taxed_in(year).fetch(:taxable), path.income_by_bracket.values.sum { |amounts| amounts.fetch(year) }, 0.1
    end
    assert_equal %w[conversions harvests], path.income_by_kind.keys & %w[conversions harvests]
    assert_equal [ [ :income, 10 ], [ :income, 12 ] ], path.income_by_bracket.keys.first(2)
  end

  private
    def health
      RetirementPlan::HealthCosts.new(taxes: taxes)
    end

    def taxes
      @taxes ||= RetirementPlan::Taxes.new(birth_years: [ 1965 ])
    end

    def income(**amounts)
      RetirementPlan::Taxes::Income.new(**amounts)
    end

    def pot(id, kind: :retirement, **options)
      Pot.new(id: id, kind: kind, growth_rate: 0, owner: :you, **options)
    end

    def simulate(strategy = nil, held: nil, spending: 20_000, health: nil)
      held ||= { pot("cash", kind: :cash, tax: :taxable) => 800_000, pot("ira", tax: :deferred) => 600_000, pot("roth", tax: :free) => 100_000 }
      balances = held.to_h { |one, amount| [ one.id, amount.to_d ] }
      RetirementPlan::Simulation.new(
        as_of: Date.new(2027, 1, 1), current_assets: balances.values.sum, annual_contribution: 0, expected_annual_return: 0, inflation_rate: 0,
        streams: [ RetirementPlan::Simulation::Stream.new(kind: "expense", annual_amount: spending) ], retirement_year: 2027, birth_year: 1965, end_age: 75,
        accounts: RetirementPlan::Simulation::Accounts.new(pool: RetirementPlan::AccountPool.new(held.keys), balances: balances, strategy: strategy), taxes: taxes, health: health
      )
    end
end
