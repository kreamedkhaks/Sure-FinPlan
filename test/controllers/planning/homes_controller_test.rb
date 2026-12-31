require "test_helper"

class Planning::HomesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: @user).destroy_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2050, 1, 1), own_income: true, streams_seeded_on: Date.current)
    @home = accounts(:property)
    sign_in @user
    ensure_tailwind_build
  end

  test "the plan offers a home's costs until it has them, then lists them" do
    get retirement_plan_url
    assert_select "[data-home-without-costs='#{@home.id}'] a[href=?]", edit_planning_home_path(@home, plan_id: @plan.id)

    get edit_planning_home_url(@home)
    assert_response :success
    assert_select "input[name='retirement_plan_home[property_tax]'][value='0.89']"
    assert_select "input[name='retirement_plan_home[property_tax_unit]'][value='percent']"

    patch planning_home_url(@home), params: { retirement_plan_home: { growth_rate_percent: "4", property_tax: "1.1", property_tax_unit: "percent", insurance: "", upkeep: "", association: "" } }
    assert_redirected_to planning_assets_path

    get retirement_plan_url
    assert_select "[data-home-without-costs]", count: 0
    assert_select "[data-follows-home]", text: "1.1% of the value of 123 Maybe Court a year"

    get planning_accounts_url
    assert_select "#planning-account-#{@home.id}-role", text: "In your net worth, growing 4% a year"
  end

  test "what a property is worth changes with the rest" do
    patch preview_planning_home_url(@home), params: { retirement_plan_home: { value: "900,000", property_tax: "1", property_tax_unit: "percent", insurance: "", upkeep: "", association: "" } }
    assert_response :success
    assert_select "template[data-step=costs]", text: "$9,000 a year"
    assert_not_equal 900_000, @home.reload.balance

    patch planning_home_url(@home), params: { retirement_plan_home: { value: "900,000", property_tax: "1", property_tax_unit: "percent", insurance: "", upkeep: "", association: "" } }
    assert_redirected_to planning_assets_path
    assert_equal 900_000, @home.reload.balance
    assert_equal 9_000, @plan.streams.find_by!(home_cost: "property_tax").current_annual_amount
  end

  test "expenses it would count twice are listed, and removed when checked" do
    twice = @plan.streams.create!(kind: "expense", name: "Home upkeep", annual_amount: 8_760)
    get edit_planning_home_url(@home)
    assert_select "input[type=checkbox][value='#{twice.id}'][checked]"

    patch planning_home_url(@home), params: { retirement_plan_home: { upkeep: "400", upkeep_unit: "money", replaced_ids: [ "", twice.id ] } }
    assert_not @plan.streams.exists?(twice.id)
  end

  test "a change is drawn with its growth and its costs, and saved nowhere" do
    @plan.update!(retirement_date: Date.new(2045, 1, 1), own_income: true, streams_seeded_on: Date.current)
    twice = @plan.streams.create!(kind: "expense", name: "Property tax", annual_amount: 6_000)

    assert_no_difference [ "RetirementPlan::Stream.count", "RetirementPlan::AccountSetting.count" ] do
      patch preview_planning_home_url(@home), params: { retirement_plan_home: { growth_rate_percent: "9", property_tax: "1.2", property_tax_unit: "percent", insurance: "", upkeep: "", association: "", replaced_ids: [ twice.id ] } }
    end

    assert_response :success
    assert_select "turbo-frame#plan-section-outlook [data-chart-compared]"
    assert_select "template[data-step=costs]", text: "$6,600 a year"
    assert_select "template[data-step=replaces]", text: "1 expense comes out of your plan"

    patch preview_planning_home_url(@home), params: { retirement_plan_home: { property_tax: "lots" } }
    assert_select "[data-chart-compared]", count: 0
    assert_select "#plan-section-outlook", text: /is not a number/
  end

  test "an amount that is no number goes back to the form" do
    patch planning_home_url(@home), params: { retirement_plan_home: { property_tax: "lots" } }

    assert_response :unprocessable_entity
    assert_select "input[value='lots']"
    assert_empty @plan.streams
  end

  test "only property of the user's own can be set" do
    get edit_planning_home_url(accounts(:investment))
    assert_response :not_found

    @home.update!(family: families(:empty), owner: users(:empty))
    get edit_planning_home_url(@home)
    assert_response :not_found
  end
end
