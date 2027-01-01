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

  test "a future purchase opens from search and saves financing without an Everyday account" do
    visit planning_assets_path
    click_on I18n.t("planning.real_assets.future")
    find("dialog input[type=search]").set("boat")
    click_on I18n.t("planning.real_assets.types.boat")
    assert_selector "[data-summary=purchase]", text: I18n.t("planning.purchases.form.words.unpriced")
    find("[data-section=purchase]").click
    # The order they are filled in makes no difference to the loan.
    select "Financed", from: "payment_method"
    find("#purchase_price").set("40000")
    find("[data-purchase-target=next]").click
    assert_selector "[data-figure=payment]", text: "533.33"
    find("#down").set("10000")
    assert_selector "[data-figure=payment]", text: "500"
    find("[data-action='purchase#menu']").click
    assert_selector "[data-summary=financing]", text: "500 a month"
    click_on I18n.t("planning.purchases.form.add")
    assert_selector "h2", text: I18n.t("planning.purchases.list.title")
    assert_equal 30_000, @plan.purchases.reload.sole.loan
  end

  test "a purchase that is refused is mended in its dialog, over the page" do
    visit planning_assets_path
    click_on I18n.t("planning.real_assets.future")
    find("dialog [data-preset=car]").click
    click_on I18n.t("planning.purchases.form.add")
    assert_selector "h3", text: I18n.t("planning.purchases.form.steps.purchase")
    find("#purchase_price").set("40000")
    find("#buy_on_year").set(Date.current.year + 3)
    find("[data-action='purchase#menu']").click
    find("[data-section=change]").click
    find("#purchase_minimum").set("90000")
    click_on I18n.t("planning.purchases.form.add")
    assert_selector "dialog", text: "Minimum"
    assert_selector "h1", text: I18n.t("planning.sections.assets.title")

    find("[data-section=change]").click
    find("#purchase_minimum").set("5000")
    click_on I18n.t("planning.purchases.form.add")
    assert_selector "[data-section-group=planned]", text: "$40,000"
    assert_equal Date.current.year + 3, @plan.purchases.reload.sole.buy_on.year
  end

  test "something already owned is added in the dialog with its original price" do
    visit planning_assets_path
    click_on I18n.t("planning.real_assets.owned")
    click_on I18n.t("planning.real_assets.types.boat")
    fill_in "retirement_plan_belonging[value]", with: "25000"
    fill_in "retirement_plan_belonging[original_price]", with: "30000"
    click_on I18n.t("planning.purchases.form.add")
    assert_selector "dialog", text: "Purchase date must be a day before today"
    assert_selector "h1", text: I18n.t("planning.sections.assets.title")
    fill_in "retirement_plan_belonging[purchased_on]", with: Date.current.last_year
    click_on I18n.t("planning.purchases.form.add")
    assert_selector "[data-section-group=vehicles]", text: "Boat"
  end

  test "a mortgage is added in the dialog, with its repayments" do
    visit planning_assets_path
    click_on I18n.t("planning.sections.assets.add")
    find("[data-preset=mortgage]").click
    # Typed any sooner, the dialog takes the focus away half way.
    assert_selector "dialog h2:focus", visible: :all
    fill_in "retirement_plan_belonging[name]", with: "Our mortgage"
    fill_in "retirement_plan_belonging[value]", with: "200000"
    fill_in "retirement_plan_belonging[interest_rate]", with: "6"
    fill_in "retirement_plan_belonging[years_left]", with: "20"
    assert_selector "dialog [data-step-text=repayments]", text: "$1,433 a month"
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
