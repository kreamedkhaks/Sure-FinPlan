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
  end
end
