require "test_helper"

class RetirementPlan::AccountProjectionTest < ActiveSupport::TestCase
  test "accounts on the plan's rate give the simulation's rows" do
    projection = project(cash: pot(:cash), ira: pot(:retirement))

    projection.rows.zip(simulation.rows).each do |row, expected|
      assert_equal expected.year, row.year
      %i[start_value contribution withdrawal growth end_value end_value_real].each do |figure|
        assert_in_delta expected.public_send(figure), row.public_send(figure), 0.001, "#{figure} in #{row.year}"
      end
    end
    assert_nil projection.depletion_year
    assert projection.survives?
  end

  test "each row's figures add up" do
    projection = project(cash: pot(:cash, growth_rate: "0.01".to_d), ira: pot(:retirement, fee_rate: "0.01".to_d, access_year: 2045, penalty_rate: "0.1".to_d))

    projection.rows.reject { |row| row.accounts.shortfall.positive? }.each do |row|
      assert_in_delta row.start_value - row.withdrawal - row.penalty + row.growth - row.fees + row.contribution, row.end_value, 0.001
    end
    assert projection.rows.any? { |row| row.penalty.positive? }
  end

  test "money out of reach leaves the plan short, and says how much there was" do
    projection = project(cash: pot(:cash), ira: pot(:retirement, access_year: 2060, locked: true))

    assert_operator projection.depletion_year, :<, 2060
    assert_operator projection.locked_at_depletion, :>, 900_000
    assert_not projection.survives?
  end

  test "says what each year took from each type of money" do
    projection = project(cash: pot(:cash), ira: pot(:retirement))
    drawn = projection.drawn_by_source

    assert_equal projection.rows.map(&:year), drawn.keys
    assert_empty drawn.fetch(2027)
    assert_equal [ :cash ], drawn.fetch(2030).keys
    assert_equal [ :pretax ], drawn.fetch(2060).keys
    row = projection.rows.find { |candidate| candidate.year == 2060 }
    assert_in_delta row.withdrawal / simulation.inflation_to_end_of(2060), drawn.fetch(2060).values.sum, 0.01
  end

  test "an account can be read at any month's end, and a December is its year's" do
    projection = project(cash: pot(:cash, growth_rate: "0.01".to_d), ira: pot(:retirement))
    row = projection.rows.third

    assert_in_delta projection.real_balance(row, :ira), projection.real_balance_in(row.year, 12, :ira), 1e-6
    assert_operator projection.real_balance_in(row.year, 6, :ira), :>, projection.real_balance_in(row.year, 3, :ira)
  end

  test "needs a balance for each account" do
    pool = RetirementPlan::AccountPool.new([ RetirementPlan::AccountPool::Pot.new(id: :cash, kind: :cash, growth_rate: 0) ])

    assert_raises(ArgumentError) { RetirementPlan::AccountProjection.new(simulation: simulation, pool: pool, balances: {}) }
  end

  private
    def simulation
      @simulation ||= RetirementPlan::Simulation.new(
        as_of: Date.new(2026, 4, 1), current_assets: 1_000_000, annual_contribution: 10_000, expected_annual_return: "0.07".to_d,
        inflation_rate: "0.03".to_d, birth_year: 1985, end_age: 90, retirement_year: 2030,
        streams: [ RetirementPlan::Simulation::Stream.new(kind: "expense", annual_amount: 30_000, seeded: true) ]
      )
    end

    def project(**pots)
      pool = RetirementPlan::AccountPool.new(pots.map { |id, options| RetirementPlan::AccountPool::Pot.new(id: id, **options) })
      RetirementPlan::AccountProjection.new(simulation: simulation, pool: pool, balances: { cash: 100_000, ira: 900_000 })
    end

    def pot(kind, growth_rate: "0.07".to_d, **options)
      { kind: kind, growth_rate: growth_rate, **options }
    end
end
