require "test_helper"

class RetirementPlan::WithdrawalOrderTest < ActiveSupport::TestCase
  AS_OF = Date.new(2026, 12, 29)

  setup do
    IncomeStatement.any_instance.stubs(:median_income).returns(BigDecimal("0"))
    IncomeStatement.any_instance.stubs(:median_expense).returns(BigDecimal("0"))
    user = users(:family_admin)
    RetirementPlan.where(user: user).destroy_all
    @plan = RetirementPlan.create!(user: user, birth_year: 1950, end_age: 90, retirement_date: Date.new(2020, 1, 1), own_income: true,
                                   tax_by_bracket: true, expected_annual_return: "0.05", inflation_rate: "0.03")
    @plan.streams.create!(kind: "expense", source: "manual", name: "Living", annual_amount: 20_000, valued_on: AS_OF)
    @usual = RetirementPlan::AccountPool::SOURCES
  end

  test "goes by the usual order until it is changed" do
    assert @plan.usual_withdrawal_order?
    assert_equal @usual, @plan.withdrawal_sources
  end

  test "moves the types given among the places they had" do
    @plan.reorder_withdrawals(%w[tax_free pretax cash])

    assert_equal %i[tax_free crypto taxable pretax health roth_paid_in cash], @plan.withdrawal_sources
    assert @plan.save
    assert_not @plan.reload.usual_withdrawal_order?
  end

  test "the usual order is kept as none" do
    @plan.reorder_withdrawals(%w[taxable cash])
    @plan.reorder_withdrawals(%w[cash taxable])

    assert_equal [], @plan.withdrawal_order
  end

  test "passes over what isn't a type of money, and refuses half an order" do
    @plan.reorder_withdrawals(%w[taxable lots cash cash])
    assert @plan.valid?

    @plan.withdrawal_order = %w[cash taxable]
    assert_not @plan.valid?
  end

  test "changes which account pays, and a copy keeps it" do
    fund, cash = accounts(:investment), accounts(:depository)
    hold({ cash => 50_000, fund => 500_000 })
    assert_equal cash.id, first_payer(@plan)

    @plan.reorder_withdrawals(%w[taxable cash])
    @plan.save!

    assert_equal fund.id, first_payer(RetirementPlan.find(@plan.id))
    assert_equal @plan.withdrawal_order, @plan.copy!(name: "Other").withdrawal_order
  end

  private
    def hold(amounts)
      Balance.where(account: @plan.eligible_funding_accounts).delete_all
      amounts.each do |account, amount|
        account.balances.create!(date: AS_OF - 1, currency: account.currency, balance: amount, start_cash_balance: amount, start_non_cash_balance: 0,
                                 cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
      end
    end

    def first_payer(plan)
      plan.simulation(as_of: AS_OF).records.first.sources.first.account_id
    end
end
