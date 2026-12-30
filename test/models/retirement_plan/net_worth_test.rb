require "test_helper"

class RetirementPlan::NetWorthTest < ActiveSupport::TestCase
  AS_OF = Date.new(2026, 1, 1)

  FakeAccount = Data.define(:id, :name, :accountable_type, :classification, :converted_balance, :balance, :accountable)

  test "today adds up to the balances, with every account in one part" do
    today = build(
      account("Depository", 1_000, role: :funds), account("Depository", 50, role: :switched_off),
      account("Property", 300_000), account("Vehicle", 20_000), account("OtherAsset", 500),
      account("CreditCard", 2_000), account("OtherLiability", 100)
    ).today

    assert_equal [ 1_000, 300_000, 20_000, 550, 2_100 ], [ today.savings, today.property, today.vehicles, today.other, today.debts ]
    assert_equal 1_000 + 50 + 300_000 + 20_000 + 500 - 2_000 - 100, today.total
  end

  test "savings follow the simulation, vehicles depreciate and the rest holds in today's money" do
    simulation = simulation_with
    net_worth = build(account("Depository", 1_000, role: :funds), account("Property", 300_000), account("Vehicle", 20_000),
                      account("CreditCard", 2_000), simulation: simulation)
    second = net_worth.rows.second

    assert_equal simulation.rows.map(&:end_value_real), net_worth.rows.map(&:savings)
    assert_equal BigDecimal("20000") * BigDecimal("0.85")**2, second.vehicles
    assert_equal [ 300_000, 2_000 ], [ second.property, second.debts ]
  end

  test "a property grows at its own rate, and the others at the one for all" do
    lake, town = account("Property", 100_000), account("Property", 300_000)
    row = build(lake, town, property_rate: BigDecimal("0.04"), own_rates: { lake.account.id => BigDecimal("-0.01"), "gone" => BigDecimal("0.5") }).rows.second

    assert_in_delta 100_000 * (0.99 / 1.02)**2 + 300_000 * (1.04 / 1.02)**2, row.property, 0.001
  end

  # On 1 July six months are left.
  test "the first year depreciates only the part of it left" do
    net_worth = build(account("Vehicle", 20_000), simulation: simulation_with(as_of: Date.new(2026, 7, 1)))

    assert_in_delta 20_000 * 0.85**0.5, net_worth.rows.first.vehicles, 0.01
  end

  # 10,000 in the loan's own currency is 20,000 in the family's.
  test "a loan the plan repays follows its payoff, shrunk by inflation, in the family's currency" do
    Loan::PayoffProjection.any_instance.stubs(:payments).returns([
      { payment_date: Date.new(2026, 6, 1), ending_balance: BigDecimal("8000") },
      { payment_date: Date.new(2026, 12, 1), ending_balance: BigDecimal("6000") },
      { payment_date: Date.new(2027, 6, 1), ending_balance: BigDecimal("0") }
    ])
    net_worth = build(account("Loan", 20_000, balance: 10_000, role: :repayments))

    assert_equal 20_000, net_worth.today.debts
    assert_in_delta 12_000 / 1.02, net_worth.rows.first.debts, 0.001
    assert_equal [ 0 ], net_worth.rows.drop(1).map(&:debts).uniq
    assert_empty net_worth.loans_left_owing

    # Paid off in June, so nothing is owed from the end of that month.
    assert_equal [ true, false ], [ 5, 6 ].map { |month| net_worth.beside_savings_in(2027, month).last.positive? }
  end

  test "what is beside the savings can be read at any month's end, and a December is its year's" do
    net_worth = build(account("Depository", 1_000, role: :funds), account("Property", 300_000), account("Vehicle", 20_000), account("CreditCard", 2_000),
                      property_rate: BigDecimal("0.04"))
    row = net_worth.rows.second

    assert_equal [ row.total - row.savings, row.debts ], net_worth.beside_savings_in(row.year, 12)
    assert_in_delta 300_000 * (1.04 / 1.02)**1.25 + 20_000 * 0.85**1.25 - 2_000, net_worth.beside_savings_in(row.year, 3).first, 0.01
  end

  test "a loan its repayments never clear keeps what is left, and is named" do
    Loan::PayoffProjection.any_instance.stubs(:payments).returns([ { payment_date: Date.new(2027, 6, 1), ending_balance: BigDecimal("500") } ])
    net_worth = build(account("Loan", 1_000, role: :repayments))

    assert_in_delta 500 / 1.02**11, net_worth.at_end.debts, 0.001
    assert_equal [ "Loan" ], net_worth.loans_left_owing.map(&:name)
  end

  test "a loan the plan has no repayments for stays owed" do
    assert_equal [ 20_000 ], build(account("Loan", 20_000)).rows.map(&:debts).uniq
  end

  test "names the retirement year and the last year" do
    net_worth = build(account("Depository", 1_000, role: :funds))

    assert_equal 2030, net_worth.at_retirement.year
    assert_equal [ 2036, 50 ], [ net_worth.at_end.year, net_worth.at_end.age ]
  end

  private
    def account(type, converted, balance: converted, role: :net_worth)
      debt = type.in?(%w[Loan CreditCard OtherLiability])
      RetirementPlan::AccountRoles::Row.new(
        account: FakeAccount.new(id: SecureRandom.uuid, name: type, accountable_type: type, classification: debt ? "liability" : "asset",
                                 converted_balance: BigDecimal(converted), balance: BigDecimal(balance), accountable: nil),
        role: role, until_year: nil
      )
    end

    def build(*rows, simulation: simulation_with, **rates)
      group = RetirementPlan::AccountRoles::Group.new(key: "all", name: "All", color: nil, total_money: nil, rows: rows)
      RetirementPlan::NetWorth.new(simulation: simulation, groups: [ group ], **rates)
    end

    def simulation_with(as_of: AS_OF)
      RetirementPlan::Simulation.new(
        as_of: as_of, current_assets: 1_000, annual_contribution: 100, expected_annual_return: BigDecimal("0.05"),
        inflation_rate: BigDecimal("0.02"), streams: [], retirement_year: 2030, birth_year: 1986, end_age: 50
      )
    end
end
