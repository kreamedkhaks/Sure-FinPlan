require "test_helper"

class Planning::SetupsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: [ @user, users(:family_member) ]).delete_all
    sign_in @user
    ensure_tailwind_build
  end

  test "needs preview features" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get planning_setup_url
    assert_response :redirect

    assert_no_difference("RetirementPlan.count") { post planning_setup_url, params: { setup: fields } }
  end

  test "a first plan goes through every screen, a later one only through its own" do
    get planning_setup_url
    assert_response :success
    assert_select "section[data-step]", 7
    assert_select "select[name='setup[birth_year]'][required]"
    assert_select "input[type=checkbox][name='setup[accounts][#{accounts(:depository).id}]'][checked]"

    post planning_setup_url, params: { setup: fields }
    get planning_setup_url
    assert_equal %w[have income spending retirement], css_select("section[data-step]").map { |section| section["data-step"] }
    assert_select "input[type=hidden][name='setup[salary]'][value='80000']"
  end

  test "creates a plan and shows what was made" do
    assert_difference -> { @user.retirement_plans.count }, 1 do
      post planning_setup_url, params: { setup: fields }
    end

    plan = @user.retirement_plans.sole
    assert_equal plan, RetirementPlan.selected_for(@user.reload)
    assert_redirected_to ready_planning_setup_path(plan_id: plan.id)

    follow_redirect!
    assert_response :success
    assert_select "[data-setup-outcome]"
    plan.streams.each { |stream| assert_select "a[href=?]", edit_retirement_plan_stream_path(stream, plan_id: plan.id) }
  end

  test "names the plan last" do
    2.times { post planning_setup_url, params: { setup: fields } }
    plan = @user.retirement_plans.find_by!(main: false)

    patch planning_setup_url(plan_id: plan.id), params: { retirement_plan: { name: "", birth_year: 1950 } }
    assert_response :unprocessable_entity

    patch planning_setup_url(plan_id: plan.id), params: { retirement_plan: { name: "Earlier", birth_year: 1950 } }
    assert_redirected_to planning_root_path
    assert_equal [ "Earlier", 1986 ], plan.reload.values_at(:name, :birth_year)
  end

  test "does not reach another user's plan" do
    other = RetirementPlan.create!(user: users(:family_member), birth_year: 1986, retirement_date: Date.new(2050, 1, 1), streams_seeded_on: Date.current)

    get ready_planning_setup_url(plan_id: other.id)
    assert_response :not_found
    patch planning_setup_url(plan_id: other.id), params: { retirement_plan: { name: "Mine" } }
    assert_response :not_found
    assert_nil other.reload.name
  end

  test "shows the form again, with its answers, without a year of birth" do
    assert_no_difference "RetirementPlan.count" do
      post planning_setup_url, params: { setup: fields.merge(birth_year: "") }
    end

    assert_response :unprocessable_entity
    assert_select "#setup-errors"
    assert_select "input[name='setup[salary]'][value='80000']"
  end

  test "does not let the form choose whose plan it is, or change a known year of birth" do
    RetirementPlan.create!(user: @user, birth_year: 1986, retirement_date: Date.new(2050, 1, 1), streams_seeded_on: Date.current)

    post planning_setup_url, params: { setup: fields.merge(birth_year: 1950, user_id: users(:family_member).id) }

    assert_equal 1986, @user.retirement_plans.find_by!(main: false).birth_year
    assert_empty users(:family_member).retirement_plans
  end

  test "previews the plan without saving it" do
    assert_no_difference [ "RetirementPlan.count", "RetirementPlan::Stream.count" ] do
      post preview_planning_setup_url, params: { setup: fields }
    end

    assert_response :success
    assert_select "turbo-frame#plan-setup-preview #plan-setup-figures"
    assert_select "[data-setup-outcome]"
    assert_select "[data-social-security]"

    post preview_planning_setup_url, params: { setup: fields, compact: "1" }
    assert_select "[data-setup-outcome]"
    assert_select "#plan-setup-figures", count: 0
  end

  test "the preview says when it needs spending" do
    accounts(:loan).destroy!
    post preview_planning_setup_url, params: { setup: fields.merge(monthly_spending: "0") }

    assert_response :success
    assert_select "turbo-frame#plan-setup-preview", text: /#{I18n.t("planning.setups.outcome.no_plan")}/
  end

  private
    def fields
      { birth_year: 1986, work_status: "working", salary: "80000", tax_rate_percent: "20", retirement_age: 60, end_age: 90, monthly_spending: "3000" }
    end
end
