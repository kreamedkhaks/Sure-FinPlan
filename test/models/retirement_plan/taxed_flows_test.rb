require "test_helper"

class RetirementPlan::TaxedFlowsTest < ActiveSupport::TestCase
  Mix = RetirementPlan::TaxedSavings::Mix

  test "a year's withdrawal covers its spending and the tax it brings" do
    simulation = simulate(mix: Mix.new(deferred: 1_000_000), streams: [ expense(60_000) ])
    _, withdrawal = simulation.yearly_flows.first
    tax = simulation.taxes_in(2027)

    assert_operator tax.federal, :>, 4_000
    assert_in_delta 60_000, withdrawal - tax.total, 0.02
    assert_equal taxes.bill(2027, RetirementPlan::Taxes::Income.new(withdrawals: withdrawal)).federal.round, tax.federal.round
  end

  test "savings that were taxed already or never are taken out whole" do
    [ Mix.new(taxable: 1_000_000), Mix.new(free: 1_000_000) ].each do |mix|
      simulation = simulate(mix: mix, streams: [ expense(60_000) ])
      assert_equal [ 0, 60_000 ], simulation.yearly_flows.first
      assert_equal 0, simulation.taxes_in(2027).total
    end
  end

  test "growth on taxable savings turns into gains that are taxed" do
    simulation = simulate(mix: Mix.new(taxable: 3_000_000), streams: [ expense(200_000) ], expected_annual_return: 0.08)

    assert_equal 0, simulation.taxes_in(2027).total
    assert_operator simulation.taxes_in(2040).federal, :>, 1_000
  end

  test "tax comes off pay, and what goes into a 401(k) comes out taxed" do
    treatment = RetirementPlan::Taxes::Treatment.new(kind: :pay, earner: 0, counted_share: 1 / 1.05.to_d, untaxed_share: 0.1.to_d / 1.05.to_d)
    contribution = RetirementPlan::Simulation::Contribution.new(own: 0.1.to_d / 1.05.to_d, employer: 0.05.to_d / 1.05.to_d)
    salary = RetirementPlan::Simulation::Stream.new(kind: "income", annual_amount: 105_000, end_year: 2036, treatment: treatment, contributions: [ contribution ])
    simulation = simulate(current_assets: 0, mix: Mix.new, streams: [ salary, expense(50_000) ], retirement_year: 2037)

    owed = taxes.bill(2027, RetirementPlan::Taxes::Income.new(people: [ RetirementPlan::Taxes::Person.new(pay: 100_000, untaxed_pay: 10_000) ]))
    assert_in_delta 105_000 - 50_000 - owed.total, simulation.yearly_flows.first.first, 0.05
    # The savings are part 401(k) by now, so living off them is taxed.
    assert_operator simulation.taxes_in(2037).federal, :>, 0
    assert_equal 0, simulation.taxes_in(2037).payroll
  end

  test "part of a year pays its part of a year's tax" do
    whole = simulate(mix: Mix.new(deferred: 1_000_000), streams: [ expense(60_000) ])
    half = simulate(mix: Mix.new(deferred: 1_000_000), streams: [ expense(60_000) ], as_of: Date.new(2027, 7, 2))

    share = half.first_year_fraction
    assert_in_delta whole.yearly_flows.first.last * share, half.yearly_flows.first.last, 1
  end

  test "a one-off is taxed whole however little of the year is left" do
    one_off = RetirementPlan::Simulation::Stream.new(kind: "one_off", annual_amount: 40_000, start_year: 2027)
    simulation = simulate(mix: Mix.new(deferred: 1_000_000), streams: [ expense(60_000), one_off ], as_of: Date.new(2027, 12, 31))
    _, withdrawal = simulation.yearly_flows.first

    # At a marginal rate of 12% to 22%, not on 40,000 for every day of a year.
    assert_in_delta 40_000 / 0.8, withdrawal, 3_000
  end

  test "savings are split as they were for a contribution that doesn't say where it goes" do
    savings = RetirementPlan::TaxedSavings.new(Mix.new(taxable: 50, deferred: 50))
    savings.add(100, alike: true)
    assert_equal [ 0.5, 0 ], [ savings.income_share, savings.gain_share ]

    savings.move(withdrawn: 0, growth: 200)
    assert_in_delta 0.25, savings.gain_share
    savings.move(withdrawn: 1_000, growth: 0)
    assert_equal [ 0, 0, 0 ], [ savings.total, savings.income_share, savings.gain_share ]
  end

  test "a plan without brackets has no tax to show" do
    simulation = RetirementPlan::Simulation.new(**inputs(streams: [ expense(60_000) ]))
    assert_nil simulation.taxes_in(2027)
    assert_equal [ 0, 60_000 ], simulation.yearly_flows.first
  end

  test "a subsidy leaves less to take out, and nothing once income is over its limit" do
    low = simulate(mix: Mix.new(deferred: 2_000_000), streams: [ expense(30_000), marketplace ], health: health)
    high = simulate(mix: Mix.new(deferred: 2_000_000), streams: [ expense(90_000), marketplace ], health: health)
    bill = low.taxes_in(2027)

    assert_operator bill.subsidy, :>, 5_000
    assert_in_delta 30_000 + 12_000 + bill.total - bill.subsidy, low.yearly_flows.first.last, 0.05
    assert_equal 0, high.taxes_in(2027).subsidy
    assert_operator low.lifetime_health, :<, 0
    assert_equal low.lifetime_taxes, low.rows.sum { |row| low.taxes_in(row.year).total }
  end

  test "a year that only earns the subsidy by paying the full premium goes without it" do
    simulation = simulate(mix: Mix.new(deferred: 2_000_000), streams: [ expense(8_000), marketplace ], health: health)
    bill = simulation.taxes_in(2027)

    assert_equal 0, bill.subsidy
    assert_in_delta 8_000 + 12_000 + bill.total, simulation.yearly_flows.first.last, 0.05
  end

  test "a year of high income is surcharged by Medicare two years later" do
    medicare = expense(3_000).with(coverage: :medicare, start_year: 2032)
    one_off = RetirementPlan::Simulation::Stream.new(kind: "one_off", annual_amount: 200_000, start_year: 2033)
    simulation = simulate(mix: Mix.new(deferred: 3_000_000), streams: [ expense(40_000), medicare, one_off ], health: health)

    assert_equal [ 2035 ], simulation.rows.map(&:year).select { |year| simulation.taxes_in(year).surcharge.positive? }
  end

  test "insurance without its costs changes nothing" do
    plain = simulate(mix: Mix.new(deferred: 2_000_000), streams: [ expense(30_000), marketplace.with(coverage: nil) ], health: health)
    unsubsidized = simulate(mix: Mix.new(deferred: 2_000_000), streams: [ expense(30_000), marketplace ])

    assert_equal plain.rows.map(&:end_value), unsubsidized.rows.map(&:end_value)
    assert_nil plain.lifetime_health
  end

  private
    def health
      RetirementPlan::HealthCosts.new(taxes: taxes)
    end

    def marketplace
      expense(12_000).with(coverage: :marketplace, end_year: 2031)
    end

    def taxes
      @taxes ||= RetirementPlan::Taxes.new(birth_years: [ 1967 ])
    end

    def expense(amount)
      RetirementPlan::Simulation::Stream.new(kind: "expense", annual_amount: amount)
    end

    def simulate(mix:, health: nil, **overrides)
      RetirementPlan::Simulation.new(**inputs(**overrides), taxes: taxes, health: health, savings_mix: mix)
    end

    def inputs(streams:, **overrides)
      { as_of: Date.new(2027, 1, 1), current_assets: 1_000_000, annual_contribution: 0, expected_annual_return: 0.05, inflation_rate: 0,
        streams: streams, retirement_year: 2027, birth_year: 1967, end_age: 90, **overrides }
    end
end
