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

  test "the asset picker leads to separate owned and future dialogs" do
    get planning_assets_path(plan_id: @plan.id)
    assert_select "a[data-turbo-frame=modal][href*='mode=future']"
    get new_planning_purchase_path(plan_id: @plan.id, mode: "future")
    assert_select "turbo-frame#modal input[type=search]"
    assert_select "a[href*='preset=rental']"
    get new_planning_purchase_path(plan_id: @plan.id, preset: "rental")
    assert_select "turbo-frame#modal [data-purchase-target=step]", count: 9
    assert_select "option[value=rental][selected]"
    assert_select "input[name='purchase[price]']"
    get new_planning_belonging_path(plan_id: @plan.id, kind: "property", preset: "rental")
    assert_select "turbo-frame#modal option[value=investment_property][selected]"
  end

  test "house opens on an overview with nine matching detail pages and editable assumptions" do
    get new_planning_purchase_path(plan_id: @plan.id, preset: "house")
    assert_response :success
    keys = %w[purchase financing usage change taxes expenses sale recurrence more]
    assert_select "[data-purchase-target=menu] button" do |rows|
      assert_equal keys, rows.map { |row| row["data-section"] }
    end
    assert_select "section[data-purchase-target=step][hidden]", count: 9
    assert_select "input[name='purchase[growth]'][value='3.9']"
    assert_select "input[name='purchase[property_tax]'][value='1.45']"
    assert_select "input[name='purchase[insurance]'][value='0.43']"
    assert_select "input[name='purchase[maintenance]'][value='1']"
  end

  test "a currently owned vehicle keeps its original price and current value" do
    post planning_belongings_path(plan_id: @plan.id, owned: 1), params: { retirement_plan_belonging: {
      kind: "vehicle", name: "Test boat", value: "25000", original_price: "30000", purchased_on: Date.current.last_year.iso8601
    } }
    assert_response :redirect
    account = @user.family.accounts.find_by!(name: "Test boat")
    assert_equal 30_000, account.opening_anchor_balance
    assert_equal 25_000, account.balance
    assert_empty @plan.purchases
  end

  test "a refused purchase answers in its dialog, and a saved one leaves it for the page" do
    dialog = { "Turbo-Frame" => "modal" }
    post planning_purchases_path(plan_id: @plan.id), params: { purchase: @fields.merge(minimum: 90_000) }, headers: dialog
    assert_response :unprocessable_entity
    assert_select "turbo-frame#modal [data-purchase-target=menu]"
    assert_includes response.body, "can’t be more than what it is worth when you buy it"

    post planning_purchases_path(plan_id: @plan.id), params: { purchase: @fields }, headers: dialog
    assert_select "turbo-frame#modal turbo-stream[action=redirect][target='#{planning_assets_path(plan_id: @plan.id)}']"

    get planning_assets_path(plan_id: @plan.id)
    assert_select "[data-section-group=planned] a[data-turbo-frame=modal][href='#{edit_planning_purchase_path(@plan.purchases.sole, plan_id: @plan.id)}']", text: /25,000/
  end

  test "a rate keeps the decimals it was given" do
    post planning_purchases_path(plan_id: @plan.id), params: { purchase: @fields.merge(apr: "6.125") }
    get edit_planning_purchase_path(@plan.purchases.sole, plan_id: @plan.id)
    assert_select "input[name='purchase[apr]'][value='6.125']"
  end

  test "purchase options survive edits and validate before saving" do
    post planning_purchases_path(plan_id: @plan.id), params: { purchase: @fields.merge(preset: "car", minimum: 7000, insurance: "2.5") }
    assert_response :redirect
    item = @plan.purchases.sole
    assert_equal "2.5", item.insurance
    get edit_planning_purchase_path(item, plan_id: @plan.id)
    assert_select "turbo-frame#modal [data-purchase-target=step]", count: 8
    patch planning_purchase_path(item, plan_id: @plan.id), params: { purchase: { minimum: 50_000 } }
    assert_response :unprocessable_entity
    assert_equal 7000, item.reload.minimum.to_i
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

  test "payments that cannot cover interest and replacement without sale are rejected" do
    [ { apr: 6, monthly_payment: 100 }, { repeat_gap: 0 } ].each do |options|
      post planning_purchases_path(plan_id: @plan.id), params: { purchase: @fields.merge(options) }
      assert_response :unprocessable_entity
    end
    assert_empty @plan.purchases
  end

  test "a purchase follows a milestone, and says so once that is here or the sale comes too early" do
    year = Date.current.year
    house = @plan.custom_milestones.new(name: "New job")
    house.criteria.build(subject: "year", operator: "in", year: year + 3, month: 5)
    house.save!
    post planning_purchases_path(plan_id: @plan.id), params: { purchase: @fields.merge(buy_on: "", buy_anchor: house.id, sell_on: "#{year + 6}-01") }
    purchase = @plan.purchases.sole
    assert_equal [ house.id, nil ], [ purchase.buy_anchor, purchase.buy_on ]
    get planning_assets_path(plan_id: @plan.id)
    assert_select "[data-section-group=planned]", text: /May #{year + 3} with New job/

    house.criteria.first.update!(year: year + 8)
    get planning_assets_path(plan_id: @plan.id)
    assert_select "[data-section-group=planned]", text: /May #{year + 8} with New job/
    assert_includes response.body, "no longer comes after its purchase"

    house.criteria.first.update!(year: year - 1)
    get planning_assets_path(plan_id: @plan.id)
    assert_includes response.body, "New job is already here"
    get edit_planning_purchase_path(purchase, plan_id: @plan.id)
    assert_select "[data-date=buy_on] [data-moment-menu-target=option][data-anchor='#{house.id}']"

    house.criteria.first.update!(year: year + 150)
    get planning_assets_path(plan_id: @plan.id)
    assert_select "[data-section-group=planned]", text: /Waits for New job/
    get delete_planning_milestone_path(house, plan_id: @plan.id)
    assert_select "[data-tied] li", text: "Car is bought with it"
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
