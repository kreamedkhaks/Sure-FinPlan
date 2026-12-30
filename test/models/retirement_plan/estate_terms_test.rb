require "test_helper"

class RetirementPlan::EstateTermsTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @year = Date.current.year
    @plan = RetirementPlan.create!(user: @user, birth_year: @year - 60, end_age: 80, retirement_date: Date.new(@year + 1, 1, 1), streams_seeded_on: Date.current)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 100)
  end

  test "a couple has two exemptions, and there is none outside dollars" do
    one = @plan.estate_terms.exemption
    assert_equal one * 2, @plan.tap { |plan| plan.partner_birth_year = 1970 }.estate_terms.exemption

    @user.family.stubs(:currency).returns("EUR")
    assert_nil @plan.estate_terms.exemption
  end

  test "rates are shares of a whole" do
    assert_not @plan.update(estate_heirs_tax_rate_percent: "101")
    assert_not @plan.update(estate_admin_rate_percent: "")
    assert @plan.reload.update(estate_heirs_tax_rate_percent: "30")
    assert_equal BigDecimal("0.3"), @plan.reload.estate_heirs_tax_rate
  end

  test "heirs are taxed on what the pre-tax accounts still hold, with tax by the brackets or without" do
    ira = accounts(:investment)
    ira.accountable.update!(subtype: "ira")
    ira.balances.delete_all
    ira.balances.create!(date: Date.current, currency: ira.currency, balance: 100_000, start_cash_balance: 100_000, start_non_cash_balance: 0,
                         cash_inflows: 0, cash_outflows: 0, flows_factor: 1)

    [ false, true ].each do |by_bracket|
      plan = RetirementPlan.find(@plan.id).tap { |one| one.update!(tax_by_bracket: by_bracket) }
      outlook = RetirementPlan::Outlook.new(plan, as_of: Date.current)
      last = outlook.account_projection.rows.last
      held = last.accounts.balances.fetch(ira.id) / outlook.simulation.inflation_to_end_of(last.year)

      assert_operator held, :>, 0
      assert_in_delta held / 4, outlook.estate(balance_sheet: balance_sheet).heirs_income_tax, 1, "by bracket: #{by_bracket}"
    end
  end

  test "a plan that can't be projected leaves no figure" do
    @plan.update!(retirement_date: nil)

    assert_nil RetirementPlan::Outlook.new(@plan, as_of: Date.current).estate(balance_sheet: balance_sheet)
  end

  private
    def balance_sheet
      @user.family.balance_sheet(user: @user)
    end
end
