require "test_helper"

class Planning::PurchasesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @plan = RetirementPlan.create!(user: @user, main: false, name: "Purchase test", birth_year: 1985,
      retirement_date: Date.new(2045, 1, 1), own_income: true, streams_seeded_on: Date.current)
    @fields = { name: "Car", kind: "vehicle", price: 25_000, loan: 20_000, buy_on: Date.current.next_year.strftime("%Y-%m") }
    sign_in @user
    ensure_tailwind_build
  end

  test "a planned purchase and its financing belong only to the displayed plan" do
    get new_planning_purchase_path(plan_id: @plan.id, kind: "vehicle")
    assert_response :success
    assert_select "input[name='purchase[growth]'][value^='-15']"
    assert_no_difference -> { @user.family.accounts.count } do
      post planning_purchases_path(plan_id: @plan.id), params: { purchase: @fields }
      assert_redirected_to planning_assets_path(plan_id: @plan.id)
      purchase = @plan.purchases.sole
      assert_equal Date.current.next_year.beginning_of_month, purchase.buy_on
      assert_includes @plan.converted_streams(as_of: Date.current).map(&:annual_amount), 5_000
      patch planning_purchase_path(purchase, plan_id: @plan.id), params: { purchase: { price: 30_000 } }
      assert_equal 30_000, purchase.reload.price
      delete planning_purchase_path(purchase, plan_id: @plan.id)
      assert_empty @plan.purchases.reload
    end
  end

  test "a loan larger than the price and a sale in the purchase month are rejected" do
    post planning_purchases_path(plan_id: @plan.id), params: { purchase: @fields.merge(loan: 26_000, sell_on: @fields[:buy_on]) }
    assert_response :unprocessable_entity
    assert_empty @plan.purchases
  end

  test "a draft can change a purchase independently and replace it on keep" do
    post planning_purchases_path(plan_id: @plan.id), params: { purchase: @fields }
    draft = @plan.start_what_if!
    draft.purchases.sole.update!(price: 27_000)
    assert_equal 25_000, @plan.purchases.sole.price
    delete planning_purchase_path(draft.purchases.sole, plan_id: @plan.id)
    assert_response :not_found
    assert_equal 27_000, draft.keep_what_if!.purchases.reload.sole.price
  end
end
