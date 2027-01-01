require "test_helper"

class Planning::BelongingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: @user).destroy_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), own_income: true, streams_seeded_on: Date.current)
    @plan.streams.create!(kind: "expense", name: "Everything", annual_amount: 40_000)
    @car = accounts(:vehicle)
    sign_in @user
    ensure_tailwind_build
  end

  test "what can be added is offered by group, and opens in the plan" do
    get choose_planning_belongings_url
    assert_response :success
    RetirementPlan::Belonging::KINDS.each { |kind| assert_select "a[data-preset='#{kind.key}']", text: /#{kind.name}/ }

    get new_planning_belonging_url(kind: "vehicle")
    assert_response :success
    assert_select "#plan-belonging-form input[name='retirement_plan_belonging[name]'][value='Vehicle']"
    assert_select "#plan-belonging-form [data-step=repayments]", count: 0

    get new_planning_belonging_url(kind: "mortgage")
    assert_select "#plan-belonging-form label", text: "Owed today"
  end

  test "a debt is added in a dialog over the page" do
    dialog = { "Turbo-Frame" => "modal" }
    get choose_planning_belongings_url, headers: dialog
    assert_select "a[data-preset=mortgage][data-turbo-frame=modal]"

    get new_planning_belonging_url(kind: "mortgage"), headers: dialog
    assert_select "turbo-frame#modal dialog #plan-belonging-form[data-turbo-frame=modal]"

    entered = { kind: "mortgage", name: "Our mortgage", value: "200000", interest_rate: "6", years_left: "20" }
    post planning_belongings_url, params: { retirement_plan_belonging: entered.merge(value: "") }, headers: dialog
    assert_response :unprocessable_entity
    assert_select "turbo-frame#modal dialog #plan-belonging-form input[value='Our mortgage']"

    post planning_belongings_url, params: { retirement_plan_belonging: entered }, headers: dialog
    assert_select "turbo-frame#modal turbo-stream[action=redirect]"
    assert @user.family.accounts.exists?(name: "Our mortgage")
  end

  test "a vehicle is added as an account of the user's" do
    assert_difference -> { @user.family.accounts.where(accountable_type: "Vehicle").count } do
      post planning_belongings_url, params: { retirement_plan_belonging: { kind: "vehicle", name: "Truck", value: "24,500" } }
    end
    assert_redirected_to planning_assets_path

    truck = @user.family.accounts.find_by!(name: "Truck")
    assert_equal [ 24_500, @user ], [ truck.balance, truck.owner ]
    get planning_assets_url
    assert_select "[data-section-group=vehicles] [data-section-item='#{truck.id}']", text: /Truck/
  end

  test "a new home goes on to its growth and costs" do
    post planning_belongings_url, params: { retirement_plan_belonging: { kind: "home", name: "Cabin", value: "300000", subtype: "townhouse" } }

    cabin = @user.family.accounts.find_by!(name: "Cabin")
    assert_equal "townhouse", cabin.subtype
    assert_redirected_to edit_planning_home_path(cabin)
  end

  test "a new mortgage's repayments become an expense until it is paid off" do
    assert_difference -> { @plan.streams.count } do
      post planning_belongings_url, params: { retirement_plan_belonging: { kind: "mortgage", name: "Our mortgage", value: "200000", interest_rate: "6", years_left: "20", repayments: "1" } }
    end

    line = @plan.streams.order(:created_at).last
    assert_equal [ "seeded_loan", "Our mortgage" ], [ line.source, line.account.name ]
    assert_in_delta 17_194, line.annual_amount, 5
    assert_in_delta Date.current.year + 20, line.end_year, 1

    assert_no_difference -> { @plan.streams.count } do
      post planning_belongings_url, params: { retirement_plan_belonging: { kind: "loan", name: "Car loan", value: "9000", interest_rate: "6", years_left: "3", repayments: "0" } }
    end
  end

  test "what can't be saved says why and keeps what was entered" do
    assert_no_difference -> { Account.count } do
      post planning_belongings_url, params: { retirement_plan_belonging: { kind: "valuables", name: "", value: "lots" } }
    end
    assert_response :unprocessable_entity
    assert_select "#plan-belonging-form", text: /Value is not a number/
    assert_select "input[name='retirement_plan_belonging[value]'][value='lots']"
  end

  test "a change is drawn beside the saved plan, and saved nowhere" do
    assert_no_difference [ -> { Account.count }, -> { Entry.count }, -> { RetirementPlan::Stream.count } ] do
      patch preview_planning_belonging_url(@car), params: { retirement_plan_belonging: { name: "Car", value: "90000" } }
      assert_response :success
      assert_select "turbo-frame#plan-section-outlook [data-chart-compared]"

      post preview_planning_belongings_url, params: { retirement_plan_belonging: { kind: "mortgage", name: "", value: "200000", interest_rate: "6", years_left: "20", repayments: "1" } }
      assert_response :success
      assert_select "template[data-step=repayments]", text: "$1,433 a month"
      # Owed, and not something more that is owned.
      assert_select "[data-stat-hint], p", text: /\AWas/, count: 0
    end
    assert_not_equal 90_000, @car.reload.balance
  end

  test "its value and name change on its account" do
    get edit_planning_belonging_url(@car)
    assert_response :success
    assert_select "#plan-belonging-form", text: /Losing 15% of its value a year/

    patch planning_belonging_url(@car), params: { retirement_plan_belonging: { name: "Old car", value: "12000" } }
    assert_redirected_to planning_assets_path
    assert_equal [ "Old car", 12_000 ], [ @car.reload.name, @car.balance ]
  end

  test "a property opens with its growth and costs" do
    get edit_planning_belonging_url(accounts(:property))
    assert_redirected_to edit_planning_home_path(accounts(:property))
  end

  test "a connected account's value stays its provider's" do
    AccountProvider.create!(account: @car, provider: plaid_accounts(:one))
    get edit_planning_belonging_url(@car)
    assert_select "input[name='retirement_plan_belonging[value]']", count: 0

    assert_no_changes -> { @car.reload.balance } do
      patch planning_belonging_url(@car), params: { retirement_plan_belonging: { value: "1" } }
    end
    assert_response :unprocessable_entity
  end

  test "only an account the user counts in their plan is found" do
    get edit_planning_belonging_url(accounts(:depository))
    assert_response :not_found
  end
end
