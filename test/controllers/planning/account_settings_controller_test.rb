require "test_helper"

class Planning::AccountSettingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1985)
    @account = accounts(:investment)
    sign_in @user
    ensure_tailwind_build
  end

  test "an account is set, and the list says how" do
    get edit_planning_account_setting_url(@account)
    assert_response :success
    assert_select "#plan-account-form"

    patch planning_account_setting_url(@account), params: { retirement_plan_account_setting: {
      growth_rate_percent: "6.5", fee_rate_percent: "0.1", access: "penalty", access_age: "60", penalty_rate_percent: "10"
    } }
    assert_redirected_to planning_accounts_path

    follow_redirect!
    assert_select "[data-planning-account='#{@account.id}'] [data-account-terms]", text: "Grows 6.5% a year · 0.1% yearly fee · 10% penalty before 60"
  end

  test "a Roth asks what was put into it, and whose it is when the plan is for two" do
    @account.accountable.update!(subtype: "roth_ira")
    get edit_planning_account_setting_url(@account)
    assert_select "select[name*='[owner]']", count: 0
    assert_select "option[selected][value='usual']", text: "The usual rules"
    assert_select "[data-step-text=access]", text: "10% penalty before 59½"

    @plan.update!(partner_birth_year: 1987, partner_name: "Sam")
    get edit_planning_account_setting_url(@account)
    assert_select "select[name*='[owner]'] option", text: "Sam"
    assert_select "select[name*='[owner]'] option", count: 2

    patch planning_account_setting_url(@account), params: { retirement_plan_account_setting: { access: "usual", owner: "partner", paid_in: "2500" } }
    setting = @plan.account_setting_for(@account)
    assert_equal [ "partner", 2_500 ], [ setting.owner, setting.paid_in ]

    get planning_accounts_url
    assert_select "[data-planning-account='#{@account.id}'] [data-account-terms]", text: "10% penalty before 59½"
  end

  test "cash asks neither for a cost nor for contributions" do
    get edit_planning_account_setting_url(accounts(:depository))
    assert_select "input[name*='[paid_in]']", count: 0
  end

  test "a setting that makes no sense goes back to the form" do
    patch planning_account_setting_url(@account), params: { retirement_plan_account_setting: { growth_rate_percent: "lots", access: "locked", access_age: "" } }

    assert_response :unprocessable_entity
    assert_select "input[value='lots']"
    assert_equal 0, @plan.account_settings.count
  end

  test "a change is drawn against the plan as it was saved, and saved nowhere" do
    @plan.update!(retirement_date: Date.new(2045, 1, 1), own_income: true, streams_seeded_on: Date.current)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 100)
    @account.balances.create!(date: Date.yesterday, currency: "USD", balance: 10_000, start_cash_balance: 10_000, start_non_cash_balance: 0, cash_inflows: 0, cash_outflows: 0, flows_factor: 1)

    get edit_planning_account_setting_url(@account)
    assert_select "turbo-frame#plan-section-outlook [data-planner-chart]"

    assert_no_difference [ "RetirementPlan.count", "RetirementPlan::AccountSetting.count" ] do
      preview growth_rate_percent: "12", access: "penalty", access_age: "60", penalty_rate_percent: "10"
    end
    assert_response :success
    assert_select "turbo-frame#plan-section-outlook [data-chart-compared]"
    assert_select "turbo-frame#plan-section-outlook", text: /Was \$/
    assert_select "template[data-step=access]", text: "10% penalty before 60"

    preview growth_rate_percent: "", access: "usual"
    assert_select "[data-chart-compared]", count: 0

    preview growth_rate_percent: "lots"
    assert_select "[data-chart-compared]", count: 0
    assert_select "#plan-section-outlook", text: /is not a number/
  end

  test "an account goes back to the plan's rate" do
    @plan.account_setting_for(@account).update!(growth_rate: "0.02")

    delete planning_account_setting_url(@account)

    assert_redirected_to planning_accounts_path
    assert_equal 0, @plan.account_settings.count
  end

  test "suggested settings are added, for a user without a saved plan too" do
    RetirementPlan.where(user: @user).delete_all

    post planning_account_settings_url

    assert_redirected_to planning_accounts_path
    plan = RetirementPlan.find_by!(user: @user)
    assert_equal plan.inflation_rate, plan.account_setting_for(accounts(:depository)).growth_rate
  end

  test "the user picks where savings go, and can go back to the first cash account" do
    patch planning_savings_account_url, params: { savings_account_id: @account.id }
    assert_equal @account, @plan.reload.savings_account
    @plan.update!(retirement_date: Date.new(2050, 1, 1))
    @plan.streams.create!(kind: "expense", name: "Everything", annual_amount: 40_000)
    get planning_flows_url
    assert_select "option[selected][value='#{@account.id}']"
    get planning_accounts_url
    assert_select "a[href='#{planning_flows_path}']", text: "Choose where leftover money goes"

    patch planning_savings_account_url, params: { savings_account_id: "" }
    assert_nil @plan.reload.savings_account
  end

  test "ordered savings targets persist with a plan, copy independently and can be cleared" do
    cash = accounts(:depository)
    fields = { "0" => { account_id: cash.id, amount: "2500.25" } }
    patch planning_savings_account_url(plan_id: @plan.id), params: { savings_account_id: @account.id, targets: fields }
    assert_equal [ [ cash.id, "2500.25" ] ], @plan.reload.savings_targets
    copy = @plan.copy!(name: "Reserves")
    patch planning_savings_account_url(plan_id: @plan.id), params: { savings_account_id: @account.id, targets: { "0" => { account_id: "", amount: "" } } }
    assert_empty @plan.reload.savings_targets
    assert_equal [ [ cash.id, "2500.25" ] ], copy.reload.savings_targets
  end

  test "invalid targets leave the previous destination unchanged" do
    cash = accounts(:depository)
    foreign = families(:empty).accounts.create!(name: "Outside", currency: "USD", balance: 1, accountable: Depository.new)
    [ [ foreign.id, "100" ], [ cash.id, "-2" ], [ @account.id, "100" ] ].each do |id, amount|
      patch planning_savings_account_url(plan_id: @plan.id), params: { savings_account_id: @account.id, targets: { "0" => { account_id: id, amount: amount } } }
      assert_redirected_to planning_flows_path(plan_id: @plan.id)
      assert_empty @plan.reload.savings_targets
      assert_nil @plan.savings_account_id
    end
  end

  test "only the user's own accounts and plans are found" do
    elsewhere = families(:empty).accounts.create!(name: "Elsewhere", currency: "USD", balance: 1, accountable: Depository.new)
    [ elsewhere, accounts(:property) ].each do |account|
      get edit_planning_account_setting_url(account)
      assert_response :not_found
      patch planning_savings_account_url, params: { savings_account_id: account.id }
      assert_response :not_found
    end

    theirs = RetirementPlan.create!(user: users(:family_member))
    patch planning_account_setting_url(@account, plan_id: theirs.id), params: { retirement_plan_account_setting: { growth_rate_percent: "1" } }
    assert_response :not_found
  end

  private
    def preview(**setting)
      patch preview_planning_account_setting_url(@account), params: { retirement_plan_account_setting: setting }
    end
end
