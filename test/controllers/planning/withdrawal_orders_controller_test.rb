require "test_helper"

class Planning::WithdrawalOrdersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1985)
    sign_in @user
  end

  test "saves an order, and goes back to the usual one" do
    patch planning_withdrawal_order_url(plan_id: @plan.id), params: { sources: %w[taxable cash] }, as: :json
    assert_response :ok
    assert_equal %i[taxable crypto cash], @plan.reload.withdrawal_sources.first(3)

    delete planning_withdrawal_order_url(plan_id: @plan.id)
    assert_response :see_other
    assert @plan.reload.usual_withdrawal_order?
  end

  test "an order can be the first thing saved about a plan" do
    RetirementPlan.where(user: @user).delete_all

    patch planning_withdrawal_order_url, params: { sources: %w[taxable cash] }, as: :json

    assert_response :ok
    assert_equal :taxable, RetirementPlan.find_by!(user: @user).withdrawal_sources.first
  end

  test "what isn't an order changes nothing" do
    [ {}, { sources: "cash" }, { sources: [ { a: 1 }, "gold" ] } ].each do |params|
      patch planning_withdrawal_order_url(plan_id: @plan.id), params: params, as: :json
      assert_response :ok
    end

    assert @plan.reload.usual_withdrawal_order?
  end

  test "another user's plan is not found" do
    theirs = RetirementPlan.create!(user: users(:family_member))

    patch planning_withdrawal_order_url(plan_id: theirs.id), params: { sources: %w[taxable cash] }, as: :json
    assert_response :not_found
    delete planning_withdrawal_order_url(plan_id: theirs.id)
    assert_response :not_found
  end

  test "needs preview features" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    patch planning_withdrawal_order_url(plan_id: @plan.id), params: { sources: %w[taxable cash] }, as: :json
    assert @plan.reload.usual_withdrawal_order?
  end
end
