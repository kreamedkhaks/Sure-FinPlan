require "test_helper"

class Planning::ComparisonsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: [ @user, users(:family_member) ]).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(Date.current.year + 15, 1, 1), streams_seeded_on: Date.current)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000)
    sign_in @user
    ensure_tailwind_build
  end

  test "says what to do with only one plan" do
    get planning_comparison_url

    assert_response :success
    assert_select "#plan-comparison", count: 0
    assert_select "main a[href='#{planning_plans_path}']"
  end

  test "sets the main plan against the next one, with the difference" do
    copy = @plan.copy!(name: "Earlier", retirement_date: @plan.retirement_date - 5.years)

    get planning_comparison_url

    assert_select "select[name=first] option[selected][value='#{@plan.id}']"
    assert_select "select[name=second] option[selected][value='#{copy.id}']"
    assert_select "[data-comparison=retirement]", text: /5 years earlier/
    assert_select "turbo-frame#comparison-success[loading=lazy]"
    assert_select "#plan-comparison-chart [data-chart-compared]"
    assert_select "#plan-comparison-chart [data-chart-legend]", text: /Main plan.*Earlier/m
    assert_select "#plan-comparison-years tbody tr", count: @plan.birth_year + @plan.end_age - Date.current.year + 1
  end

  test "an open What If is set against its own plan" do
    copy = @plan.copy!(name: "Earlier")
    draft = copy.start_what_if!
    @user.select_retirement_plan(draft)

    get planning_comparison_url

    assert_select "select[name=first] option[selected][value='#{copy.id}']"
    assert_select "select[name=second] option[selected][value='#{draft.id}']"
  end

  test "names a plan that has nothing to project" do
    copy = @plan.copy!(name: "Unset", retirement_date: nil)

    get planning_comparison_url(first: @plan.id, second: copy.id)

    assert_response :success
    assert_select "#plan-comparison", text: /Nothing to project yet, so no figures: Unset/
  end

  test "two equal plans have the same chance of success" do
    copy = @plan.copy!(name: "Same")

    get success_planning_comparison_url(first: @plan.id, second: copy.id)

    assert_response :success
    assert_select "[data-success-rate]", count: 2
    assert_select "[data-success-difference='0']"
  end
end
