require "test_helper"

class Planning::WhatIfsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: [ @user, users(:family_member) ]).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(Date.current.year + 15, 1, 1), streams_seeded_on: Date.current)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000)
    sign_in @user
    ensure_tailwind_build
  end

  test "starts a draft and opens it" do
    post planning_plan_what_if_url(@plan)

    draft = @plan.reload.what_if
    assert_redirected_to planning_root_path
    follow_redirect!
    assert_select "#plan-bar[data-plan='#{draft.id}'] #what-if"
    assert_select "#what-if a[href='#{planning_comparison_path(first: @plan.id, second: draft.id)}']"
  end

  test "keeps the changes in the plan" do
    @plan.start_what_if!.update!(end_age: 95)

    patch planning_plan_what_if_url(@plan)

    assert_equal 95, @plan.reload.end_age
    assert_equal [ @plan ], @user.retirement_plans.to_a
    assert_equal @plan, RetirementPlan.selected_for(@user.reload)
  end

  test "discards the changes" do
    @plan.start_what_if!.update!(end_age: 95)

    delete planning_plan_what_if_url(@plan)

    assert_equal 90, @plan.reload.end_age
    assert_equal [ @plan ], @user.retirement_plans.to_a
  end

  test "there is nothing to keep or discard without a draft" do
    patch planning_plan_what_if_url(@plan)
    assert_response :not_found
    delete planning_plan_what_if_url(@plan)
    assert_response :not_found
  end
end
