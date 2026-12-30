require "test_helper"

class Planning::OverviewsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: @user).delete_all
    sign_in @user
    ensure_tailwind_build
  end

  test "shows net worth, and invites a plan without creating one" do
    assert_no_difference "RetirementPlan.count" do
      get planning_root_url
    end

    assert_response :success
    assert_select "#planning-net-worth", text: /#{Regexp.escape(@user.family.balance_sheet(user: @user).net_worth_money.format)}/
    assert_select "#planning-retirement a[href='#{planning_setup_path}']"
  end

  test "shows a saved plan's answer and chart, and leaves the table to the planner" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(Date.current.year + 15, 1, 1), streams_seeded_on: Date.current)
    plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000, source: "manual")

    get planning_root_url

    assert_select "h1.sr-only", text: I18n.t("planning.overviews.show.title")
    assert_select "#planning-retirement [data-planner-chart]"
    assert_select "#retirement-planner-table", count: 0
  end

  test "projects the whole net worth, starting from the figure shown today" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(Date.current.year + 15, 1, 1), streams_seeded_on: Date.current)
    plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000, source: "manual")
    today = @user.family.balance_sheet(user: @user).net_worth_money.format(precision: 0)

    get planning_root_url

    assert_select "#projected-net-worth [data-net-worth='today']", text: today
    assert_select "#projected-net-worth [data-net-worth='retirement']"
    assert_select "#projected-net-worth-table tbody tr", count: plan.birth_year + plan.end_age - Date.current.year + 2
  end

  test "leads with a large net worth chart, and shows each step's items as cards under it" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(Date.current.year + 15, 1, 1), streams_seeded_on: Date.current)
    living = plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000, source: "manual")

    get planning_root_url(tab: "expenses")

    outlook = RetirementPlan::Outlook.new(plan, as_of: Date.current)
    final = outlook.net_worth(balance_sheet: @user.family.balance_sheet(user: @user)).at_end
    assert_select "#net-worth-chart [data-year='#{final.year}'] template", text: /#{Regexp.escape(Money.new(final.total, "USD").format(precision: 0))}/
    assert_select "#planning-steps-cards [role=tab][aria-selected=true]", text: I18n.t("planning.overviews.show.tabs.expenses")
    assert_select "#plan-spending a[data-section-item='#{living.id}']", text: /Living/
    assert_select "#plan-accounts [data-section-item='#{accounts(:depository).id}'][href*='account_settings']"
    assert_select "#plan-assets [data-section-item='#{accounts(:property).id}']"
    assert_operator response.body.index("net-worth-chart"), :<, response.body.index("planning-net-worth")
  end

  test "an item changed from a card goes back to its tab" do
    stream = RetirementPlan.create!(user: @user).streams.create!(kind: "expense", name: "Living", annual_amount: 10_000)
    page = planning_root_url(tab: "expenses")

    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: { name: "Rent" } }, headers: { "Referer" => page }
    assert_redirected_to page

    patch planning_account_setting_url(accounts(:depository)), params: { retirement_plan_account_setting: { growth_rate_percent: "2" } }, headers: { "Referer" => page }
    assert_redirected_to page
  end

  test "a plan with nothing to project yet shows no projected net worth" do
    RetirementPlan.create!(user: @user, streams_seeded_on: Date.current)

    get planning_root_url

    assert_response :success
    assert_select "#projected-net-worth", count: 0
  end

  test "a plan that retires as early as possible shows the year found" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, mode: "fire", streams_seeded_on: Date.current)
    plan.streams.create!(kind: "expense", name: "Living", annual_amount: 1, source: "manual")

    get planning_root_url

    assert_select "#retirement-planner-milestones [data-marker='retirement']"
  end
end
