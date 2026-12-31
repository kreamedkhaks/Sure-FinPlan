require "test_helper"

# The steps of a plan with a list beside a chart: income, expenses, assets and flows.
class Planning::SectionsControllerTest < ActionDispatch::IntegrationTest
  PAGES = { income: "/planning/income", expenses: "/planning/expenses", assets: "/planning/assets", flows: "/planning/flows" }.freeze

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: [ @user, users(:family_member) ]).delete_all
    @year = Date.current.year
    @plan = RetirementPlan.create!(user: @user, birth_year: @year - 40, retirement_date: Date.new(@year + 20, 1, 1), streams_seeded_on: Date.current, own_income: true)
    @pay = @plan.streams.create!(kind: "income", name: "Salary", income_type: "salary", annual_amount: 90_000, tax_rate: 0.2, contribution_rate_percent: 5, end_anchor: "retirement")
    @living = @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 30_000)
    sign_in @user
    ensure_tailwind_build
  end

  test "are for users with preview access" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    PAGES.each_value do |path|
      get path
      assert_redirected_to root_path
    end
  end

  test "invite a plan first, and write none" do
    @plan.destroy!

    assert_no_difference "RetirementPlan.count" do
      PAGES.each_value do |path|
        get path
        assert_response :success
        assert_select "main a[href='#{planning_setup_path}']"
      end
    end
  end

  test "each is a step in the menu, marked as the one open" do
    PAGES.each_value do |path|
      get path
      assert_select "#planning-steps a", count: 7
      assert_select "#planning-steps a[aria-current=page][href='#{path}']", count: 1
      assert_select "#planning-steps-menu a[href='#{path}']"
    end
    get planning_accounts_path
    assert_select "#planning-steps a[aria-current=page]", count: 0
    assert_select "#planning-steps-menu", count: 0
  end

  test "a plan with nothing to project says what it needs, and lists its lines" do
    @plan.update!(retirement_date: nil)

    PAGES.each_value do |path|
      get path
      assert_response :success
      assert_select "[data-planner-needs=retirement_date]"
      assert_select "[data-section-item]"
      assert_select "[data-planner-chart]", count: 0
    end
  end

  test "another user's plan is not found" do
    theirs = RetirementPlan.create!(user: users(:family_member))
    get planning_income_url(plan_id: theirs.id)
    assert_response :not_found
  end

  test "income lists each line in its group, with a chart of what they come to" do
    @plan.streams.create!(kind: "income", name: "Pension", income_type: "pension", annual_amount: 10_000, start_year: @year + 25)
    get planning_income_url

    assert_select "[data-section-group=work] [data-group-total]", text: "$90K"
    assert_select "[data-section-group=work] [data-section-item='#{@pay.id}'][href*='#{@pay.id}/edit']", text: /Salary/
    assert_select "[data-section-group=benefits] [data-group-total]", text: "From #{@year + 25}"
    assert_select "[data-section-item='#{@living.id}']", count: 0
    assert_select "#plan-income-chart [data-chart-legend]", text: /Salary.*Pension/m
    assert_select "a[data-section-add][href*='side=income']", count: 1
  end

  test "expenses offer the costs of a home that has none in the plan" do
    get planning_expenses_url

    assert_select "[data-section-group=living] [data-section-item='#{@living.id}']", text: /Living/
    assert_select "[data-home-without-costs='#{accounts(:property).id}']"
    assert_select "#plan-spending-chart"
  end

  test "assets are what the plan does not fund from, with what is owed apart" do
    get planning_assets_url

    assert_select "[data-section-group=property] [data-section-item='#{accounts(:property).id}']"
    assert_select "[data-section-group=debts] [data-section-item='#{accounts(:loan).id}']"
    assert_select "[data-section-item='#{accounts(:depository).id}']", count: 0
    assert_select "#plan-assets-chart"
  end

  test "flows say where savings go and the order accounts are drawn on" do
    accounts(:investment).balances.create!(date: Date.current, balance: 10_000, currency: "USD")
    get planning_flows_url

    assert_select "[data-section-group=saving] [data-section-item='#{@pay.contributions.first.id}']", text: /5%/
    order = @plan.account_pool(as_of: Date.current).pool.order_in(@year + 20).map(&:id)
    assert_equal order, css_select("[data-section-group=drawing] [data-section-item]").map { |item| item["data-section-item"] }.first(order.size)
    assert_select "select[name=savings_account_id]"

    patch planning_savings_account_url, params: { savings_account_id: accounts(:investment).id }, headers: { "Referer" => planning_flows_url }
    assert_redirected_to planning_flows_url
    follow_redirect!
    assert_select "[data-section-item=left-over]", text: /#{accounts(:investment).name}/
  end

  test "flows say where required withdrawals that aren't spent go" do
    accounts(:investment).balances.create!(date: Date.current, balance: 10_000, currency: "USD")
    get planning_flows_url
    assert_select "[data-unspent-withdrawals]", count: 0

    accounts(:investment).accountable.update!(subtype: "ira")
    @plan.update!(tax_by_bracket: true)
    get planning_flows_url
    assert_select "[data-unspent-withdrawals]", text: /#{Regexp.escape(@plan.reload.unspent_withdrawals_account(as_of: Date.current).name)}/
  end

  test "no more is taken out than the accounts held" do
    # What always goes in would go in and out again.
    @pay.contributions.first.update!(funding: "income")
    @plan.streams.create!(kind: "expense", name: "Yachts", annual_amount: 5_000_000)
    get planning_flows_url

    assert_response :success
    assert_operator @plan.reload.simulation(as_of: Date.current).rows[10].withdrawal, :>, 0
    assert_select "#plan-flows-chart [data-year='#{@year + 10}'] [data-chart-part]", count: 0
  end
end
