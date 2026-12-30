require "test_helper"

class Planning::PlansControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: [ @user, users(:family_member) ]).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(Date.current.year + 15, 1, 1), streams_seeded_on: Date.current)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000)
    sign_in @user
    ensure_tailwind_build
  end

  test "lists the user's plans, and lets every one but the main be deleted" do
    copy = @plan.copy!(name: "Earlier")

    get planning_plans_url

    assert_response :success
    assert_select "[data-plan-row='#{@plan.id}'][data-selected]", text: /#{I18n.t("planning.plans.main")}/
    assert_select "[data-plan-row='#{copy.id}']", text: /Earlier/
    assert_select "form[action='#{planning_plan_path(copy)}'] input[name=_method][value=delete]"
    assert_select "form[action='#{planning_plan_path(@plan)}']", count: 0
  end

  test "invites a first plan" do
    @plan.destroy!

    get planning_plans_url

    assert_select "a[href='#{planning_setup_path}']"
  end

  test "copies a plan under a name and opens it" do
    assert_difference -> { @user.retirement_plans.count }, 1 do
      post planning_plans_url(from: @plan.id), params: { retirement_plan: { name: "Earlier" } }
    end

    copy = @user.retirement_plans.find_by!(name: "Earlier")
    assert_redirected_to planning_root_path
    assert_equal copy, RetirementPlan.selected_for(@user.reload)
    assert_equal [ "Living" ], copy.streams.map(&:name)
  end

  test "refuses a copy without a name or with one already used" do
    @plan.copy!(name: "Earlier")

    [ "", "Earlier" ].each do |name|
      assert_no_difference "RetirementPlan.count" do
        post planning_plans_url(from: @plan.id), params: { retirement_plan: { name: name } }
      end
      assert_response :unprocessable_entity
    end
  end

  test "saves a What If as a plan of its own" do
    draft = @plan.start_what_if!

    assert_no_difference "RetirementPlan.count" do
      post planning_plans_url(from: draft.id), params: { retirement_plan: { name: "Earlier" } }
    end

    assert_not draft.reload.what_if?
    assert_equal draft, RetirementPlan.selected_for(@user.reload)
  end

  test "renames a plan" do
    patch planning_plan_url(@plan), params: { retirement_plan: { name: "Mine", main: false, user_id: users(:family_member).id } }

    assert_redirected_to planning_plans_path
    assert_equal [ "Mine", true, @user ], [ @plan.reload.name, @plan.main?, @plan.user ]
  end

  test "deletes a plan, but not the main one" do
    copy = @plan.copy!(name: "Earlier")

    delete planning_plan_url(copy)
    delete planning_plan_url(@plan)

    assert_equal I18n.t("planning.plans.destroy.main_plan"), flash[:alert]
    assert_equal [ @plan ], @user.retirement_plans.to_a
  end

  test "another user's plan is not found" do
    other = RetirementPlan.create!(user: users(:family_member))

    [
      -> { get edit_planning_plan_url(other) },
      -> { delete planning_plan_url(other) },
      -> { post planning_plans_url(from: other.id), params: { retirement_plan: { name: "Mine" } } },
      -> { patch planning_plan_selection_url(other) },
      -> { post planning_plan_what_if_url(other) },
      -> { get retirement_plan_url(plan_id: other.id) },
      -> { get planning_comparison_url(first: @plan.id, second: other.id) }
    ].each do |request|
      request.call
      assert_response :not_found
    end
  end

  test "the planning pages show the chosen plan, and the Plan page the main one" do
    copy = @plan.copy!(name: "Earlier", safe_withdrawal_rate: "0.03")
    patch planning_plan_selection_url(copy)

    [ planning_root_url, planning_accounts_url, retirement_plan_url ].each do |url|
      get url
      assert_select "#plan-bar[data-plan='#{copy.id}']"
    end

    get plan_url
    assert_select "#retirement-plan-summary a[href='#{retirement_plan_path(plan_id: @plan.id, tab: "main")}']"
  end

  # A page left open while another plan is chosen elsewhere.
  test "a form saves to the plan it was opened for" do
    copy = @plan.copy!(name: "Earlier")
    @user.select_retirement_plan(copy)

    patch retirement_plan_url(plan_id: @plan.id), params: { retirement_plan: { end_age: 95 } }
    post retirement_plan_streams_url(plan_id: @plan.id), params: { retirement_plan_stream: { kind: "income", name: "Pension", annual_amount: 1 } }
    patch planning_account_url(accounts(:crypto), plan_id: @plan.id), params: { funds: "0" }

    assert_equal [ 95, 90 ], [ @plan.reload.end_age, copy.reload.end_age ]
    assert_equal [ 2, 1 ], [ @plan.streams.count, copy.streams.count ]
    assert_not_includes @plan.funding_account_ids, accounts(:crypto).id
    assert_includes copy.funding_account_ids, accounts(:crypto).id
  end

  test "is closed without preview features" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get planning_plans_url
    assert_response :redirect
    assert_no_difference("RetirementPlan.count") { post planning_plan_what_if_url(@plan) }
  end
end
