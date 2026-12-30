require "application_system_test_case"

# Changing what comes off a plan's estate, in a browser.
class PlanningEstateTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true), show_ai_sidebar: false)
    RetirementPlan.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1960, end_age: 90, retirement_date: Date.new(2020, 1, 1), streams_seeded_on: Date.current)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 1_000, source: "manual")
    account = accounts(:investment)
    account.balances.delete_all
    account.balances.create!(date: Date.current, currency: account.currency, balance: 100_000, start_cash_balance: 100_000, start_non_cash_balance: 0,
                             cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
    sign_in @user
  end

  test "a user sees what a rate leaves before saving it" do
    visit planning_assets_path
    assert_no_selector "#plan-estate [data-estate='to_heirs']"

    click_link I18n.t("retirement_plans.estate.change")
    fill_in I18n.t("planning.estates.edit.estate_charity_rate"), with: "10"

    assert_selector "[data-section-outlook] [data-estate='to_heirs']"
    assert_equal 0, @plan.reload.estate_charity_rate

    click_button I18n.t("retirement_plans.inputs.keep")
    assert_text I18n.t("planning.estates.update.success")
    assert_selector "#plan-estate [data-estate='to_heirs']"
    assert_equal BigDecimal("0.1"), @plan.reload.estate_charity_rate
  end
end
