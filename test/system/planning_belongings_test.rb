require "application_system_test_case"

class PlanningBelongingsTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true), show_ai_sidebar: false)
    RetirementPlan.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: Date.current.year - 40, end_age: 90, retirement_date: Date.new(Date.current.year + 25, 1, 1), streams_seeded_on: Date.current, own_income: true)
    @plan.streams.create!(kind: "expense", name: "Everything", amount: "3000", amount_period: "month")
    sign_in @user
  end

  test "a mortgage is added beside the chart, with its repayments" do
    visit planning_assets_path
    click_on I18n.t("planning.sections.assets.add")
    find("[data-preset=mortgage]").click

    fill_in "retirement_plan_belonging[name]", with: "Our mortgage"
    fill_in "retirement_plan_belonging[value]", with: "200000"
    fill_in "retirement_plan_belonging[interest_rate]", with: "6"
    fill_in "retirement_plan_belonging[years_left]", with: "20"
    assert_selector "[data-step-text=repayments]", text: "$1,433 a month"
    click_on I18n.t("planning.panel.add")

    assert_selector "[data-section-group=debts]", text: "Our mortgage"
    assert_equal 200_000, @user.family.accounts.find_by!(name: "Our mortgage").balance
    visit planning_expenses_path
    assert_selector "[data-section-item]", text: "Our mortgage"
  end

  test "what a vehicle is worth changes in its panel" do
    car = accounts(:vehicle)
    visit planning_assets_path
    find("[data-section-item='#{car.id}']").click
    fill_in "retirement_plan_belonging[value]", with: "9000"
    assert_selector "[data-chart-compared]", visible: :all
    click_on I18n.t("retirement_plans.inputs.keep")

    assert_selector "[data-section-item='#{car.id}']", text: "$9,000"
    assert_equal 9_000, car.reload.balance
  end
end
