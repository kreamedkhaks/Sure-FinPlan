require "application_system_test_case"

# Finding a tax strategy and trying it as a What If, in a browser.
class PlanningOptimizerTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true), show_ai_sidebar: false)
    RetirementPlan.where(user: @user).delete_all
    year = Date.current.year
    @plan = RetirementPlan.create!(user: @user, birth_year: year - 62, end_age: 80, retirement_date: Date.new(year, 1, 1), streams_seeded_on: Date.current, tax_by_bracket: true)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 40_000, source: "manual")
    accounts(:investment).accountable.update!(subtype: "ira")
    { accounts(:depository) => 300_000, accounts(:investment) => 900_000 }.each do |account, amount|
      account.balances.delete_all
      account.balances.create!(date: Date.current, currency: account.currency, balance: amount, start_cash_balance: amount, start_non_cash_balance: 0,
                               cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
    end
    sign_in @user
  end

  test "a user finds the best strategy and tries it beside their plan" do
    visit planning_optimization_path
    assert_selector "#optimizer-strategies [data-strategy='best-1']", wait: 30

    within("[data-strategy='best-1']") { click_button I18n.t("retirement_plans.optimizer.try") }

    # The comparison works out both plans before it shows. Its notice goes away
    # by itself, so the page is what to wait for.
    assert_selector "h1", text: I18n.t("planning.comparisons.show.title"), wait: 30
    assert_predicate @plan.reload.what_if, :present?
    assert_nil @plan.strategy_bracket
    assert_selector "#tried-strategy"

    assert_button I18n.t("planning.plans.bar.keep")

    click_link I18n.t("retirement_plans.comparison.other_strategies")
    assert_selector "[data-strategy='best-1']", text: I18n.t("retirement_plans.optimizer.trying"), wait: 30
  end

  test "another measure and strategy change the chart and leave the list" do
    visit planning_optimization_path
    assert_selector "[data-strategy-chart='taxes']", wait: 30

    click_link I18n.t("retirement_plans.strategy_chart.measures.estate")
    assert_selector "[data-strategy-chart='estate']"
    within("#strategy-chart") { find("select[name=strategy] option[value='best-2']", visible: :all).select_option }
    assert_selector "#strategy-chart select option[value='best-2'][selected]", visible: :all
    assert_selector "[data-strategy-chart='estate']"
    assert_selector "#optimizer-strategies [data-strategy='best-1']"
  end

  test "on a phone every strategy's button is on the screen" do
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 390, height: 844, deviceScaleFactor: 1, mobile: true)
    visit planning_optimization_path
    assert_selector "[data-strategy-card='best-1']", wait: 30

    assert_no_selector "#optimizer-strategies"
    button = find("[data-strategy-card='best-1'] button").native.rect
    assert_operator button.x + button.width, :<=, 390
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end
