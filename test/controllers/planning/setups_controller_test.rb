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

  test "asks for the year of birth only until it is known" do
    get planning_setup_url
    assert_response :success
    assert_select "input[name='setup[birth_year]']"

    RetirementPlan.create!(user: @user, birth_year: 1986, retirement_date: Date.new(2050, 1, 1), streams_seeded_on: Date.current)
    get planning_setup_url
    assert_select "input[name='setup[birth_year]']", count: 0
    assert_select "input[name='setup[name]'][required]"
  end

  test "creates a plan and opens it" do
    assert_difference -> { @user.retirement_plans.count }, 1 do
      post planning_setup_url, params: { setup: fields }
    end

    assert_redirected_to planning_root_path
    assert_equal @user.retirement_plans.sole, RetirementPlan.selected_for(@user.reload)
    follow_redirect!
    assert_response :success
  end

  test "shows the form again with what is missing" do
    assert_no_difference "RetirementPlan.count" do
      post planning_setup_url, params: { setup: fields.merge(monthly_spending: "") }
    end

    assert_response :unprocessable_entity
    assert_select "#setup-errors"
    assert_select "input[name$='[amount]'][value='80000']"

    post planning_setup_url, params: { setup: fields.merge(monthly_spending: "3000", retirement_age: "") }
    assert_select "input[name='setup[monthly_spending]'][value='3000']"
  end

  test "does not let the form choose whose plan it is, or change a known year of birth" do
    RetirementPlan.create!(user: @user, birth_year: 1986, retirement_date: Date.new(2050, 1, 1), streams_seeded_on: Date.current)

    post planning_setup_url, params: { setup: fields.merge(name: "Second", birth_year: 1950, user_id: users(:family_member).id) }

    assert_equal 1986, @user.retirement_plans.find_by!(name: "Second").birth_year
    assert_empty users(:family_member).retirement_plans
  end

  test "previews the plan without saving it" do
    assert_no_difference [ "RetirementPlan.count", "RetirementPlan::Stream.count" ] do
      post preview_planning_setup_url, params: { setup: fields }
    end

    assert_response :success
    assert_select "turbo-frame#plan-setup-preview #plan-setup-figures"
    assert_select "[data-planner-outcome]"
  end

  test "the preview says what is missing" do
    post preview_planning_setup_url, params: { setup: fields.merge(retirement_age: "") }

    assert_response :success
    assert_select "turbo-frame#plan-setup-preview", text: /#{I18n.t("activemodel.attributes.retirement_plan/setup.retirement_age")}/
    assert_select "#plan-setup-figures", count: 0
  end

  private
    def fields
      { birth_year: 1986, retirement_age: 60, end_age: 90, monthly_spending: "3000", no_income: "0",
        incomes_attributes: { "0" => { income_type: "salary", earner: "you", amount: "80000", amount_period: "year", tax_rate_percent: "20" } } }
    end
end
