require "test_helper"

class RetirementPlans::WithdrawalOrderComponentTest < ViewComponent::TestCase
  setup do
    @plan = RetirementPlan.create!(user: users(:family_admin), main: false, name: "Order", birth_year: 1985)
    @cash = Account.new(name: "Checking", accountable: Depository.new)
    @fund = Account.new(name: "Brokerage", accountable: Investment.new(subtype: "brokerage"))
    @roth = Account.new(name: "My Roth", accountable: Investment.new(subtype: "roth_ira"))
  end

  test "lists the types of money the plan has, in its order" do
    @plan.reorder_withdrawals(%w[tax_free cash])
    render_order(@cash, @fund, @roth)

    assert_equal %w[tax_free taxable roth_paid_in cash], rows
    assert_selector "[data-sortable-list-id='tax_free']", text: "My Roth"
    assert_text I18n.t("retirement_plans.withdrawal_order.reset")
    assert_no_selector "[data-withdrawal-years]"
  end

  test "the usual order has nothing to go back to, and one type nothing to move" do
    render_order(@cash, @fund)
    assert_equal %w[cash taxable], rows
    assert_no_text I18n.t("retirement_plans.withdrawal_order.reset")

    render_order(@cash)
    assert_no_selector "#withdrawal-order"
  end

  test "says when each type pays and how much, and which never does" do
    render_order(@cash, @fund, @roth, drawn: { 2030 => { cash: 20_000 }, 2031 => { cash: 10_000, taxable: 10_000 }, 2032 => { taxable: 20_000 } })

    assert_selector "[data-sortable-list-id='cash'] [data-withdrawal-years]", text: "Ages 45 to 46, $30,000"
    assert_selector "[data-sortable-list-id='taxable'] [data-withdrawal-years]", text: "Ages 46 to 47, $30,000"
    assert_selector "[data-sortable-list-id='tax_free'] [data-withdrawal-years]", text: "Not used"
    assert_equal [ 24, 12, 0 ], page.all("[data-sortable-list-id='cash'] [aria-hidden] span").map { |bar| bar[:style][/\d+/].to_i }
  end

  private
    def render_order(*accounts, drawn: nil)
      projection = drawn && stub(drawn_by_source: drawn, rows: drawn.keys.map { |year| stub(year: year) }, simulation: stub(birth_year: 1985), pool: stub(pots: []))
      render_inline(RetirementPlans::WithdrawalOrderComponent.new(plan: @plan, projection: projection, accounts: accounts))
    end

    def rows
      page.all("[data-sortable-list-target='item']").map { |row| row["data-sortable-list-id"] }
    end
end
