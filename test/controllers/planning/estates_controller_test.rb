require "test_helper"

class Planning::EstatesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: @user).delete_all
    year = Date.current.year
    @plan = RetirementPlan.create!(user: @user, birth_year: year - 40, retirement_date: Date.new(year + 20, 1, 1), streams_seeded_on: Date.current)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 1_000)
    sign_in @user
    ensure_tailwind_build
  end

  test "the assets page says what the estate keeps" do
    get planning_assets_path

    assert_select "#plan-estate [data-estate=net]"
    assert_select "#plan-estate [data-estate=to_heirs]", count: 0

    @plan.update!(estate_charity_rate: 0.1)
    get planning_assets_path
    assert_select "#plan-estate [data-estate=to_heirs]"
  end

  test "changes the rates of the plan it names" do
    other = @plan.copy!(name: "Other")

    get edit_planning_estate_path(plan_id: other.id)
    assert_response :success
    assert_select "#plan-estate-form"

    patch planning_estate_path(plan_id: other.id), params: { retirement_plan: { estate_heirs_tax_rate_percent: "30", estate_stepped_up_basis: "0" } }
    assert_redirected_to planning_assets_path
    assert_equal [ BigDecimal("0.3"), false ], other.reload.then { |plan| [ plan.estate_heirs_tax_rate, plan.estate_stepped_up_basis ] }
    assert_equal BigDecimal("0.25"), @plan.reload.estate_heirs_tax_rate
  end

  test "a preview shows what the rates would leave, and saves nothing" do
    patch preview_planning_estate_path(plan_id: @plan.id), params: { retirement_plan: { estate_charity_rate_percent: "10" } }

    assert_response :success
    assert_select "turbo-frame##{RetirementPlans::SectionOutlookComponent::FRAME} [data-estate=to_heirs]"
    assert_equal 0, @plan.reload.estate_charity_rate

    patch preview_planning_estate_path(plan_id: @plan.id), params: { retirement_plan: { estate_charity_rate_percent: "150" } }
    assert_response :success
    assert_select "[data-estate=to_heirs]", count: 0
    assert_select "[data-estate=net]"
  end

  test "says what is wrong with a rate" do
    patch planning_estate_path(plan_id: @plan.id), params: { retirement_plan: { estate_admin_rate_percent: "150" } }

    assert_response :unprocessable_entity
    assert_equal BigDecimal("0.01"), @plan.reload.estate_admin_rate
  end

  test "is for users with preview access, and their own plans" do
    theirs = RetirementPlan.create!(user: users(:family_member), birth_year: 1980)
    get edit_planning_estate_path(plan_id: theirs.id)
    assert_response :not_found

    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))
    get edit_planning_estate_path
    assert_redirected_to root_path
  end
end
