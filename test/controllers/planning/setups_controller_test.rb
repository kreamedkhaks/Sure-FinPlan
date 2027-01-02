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

  test "a later plan comes filled in from the main one" do
    get planning_setup_url
    assert_response :success
    assert_select "section[data-step]", 8
    assert_select "form[data-plan-setup-filled-in-value=false]"
    assert_select "input[name='setup[you][birth_year]'][required]:not([disabled])"
    assert_select "input[type=checkbox][name='setup[accounts][#{accounts(:depository).id}]'][checked]"

    post planning_setup_url, params: { setup: fields }
    get planning_setup_url
    assert_select "form[data-plan-setup-filled-in-value=true]"
    assert_select "input[name='setup[you][birth_year]'][value='1986']"
    assert_select "input[type=hidden][name='setup[you][salary]'][value='80000']"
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

  test "asks what each type of account grows by" do
    get planning_setup_url
    assert_select "section[data-step=growth] [data-plan-setup-target=realGrowth]", RetirementPlan::TypeGrowth::TYPES.size

    post planning_setup_url, params: { setup: fields.merge(brokerage_growth_percent: "6", cash_growth_percent: "", inflation_percent: "2.5") }
    plan = @user.retirement_plans.sole
    assert_equal [ 0.06, 0.001, 0.025 ], [ plan.expected_annual_return, plan.cash_growth_rate, plan.inflation_rate ].map(&:to_f)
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
      post planning_setup_url, params: { setup: fields(birth_year: "") }
    end

    assert_response :unprocessable_entity
    assert_select "#setup-errors"
    assert_select "input[name='setup[you][salary]'][value='80000']"
  end

  test "does not let the form choose whose plan it is, but takes a corrected year of birth" do
    RetirementPlan.create!(user: @user, birth_year: 1986, retirement_date: Date.new(2050, 1, 1), streams_seeded_on: Date.current)

    post planning_setup_url, params: { setup: fields(birth_year: 1950, user_id: users(:family_member).id) }

    assert_equal 1950, @user.retirement_plans.find_by!(main: false).birth_year
    assert_empty users(:family_member).retirement_plans
  end

  test "previews the plan without saving it" do
    assert_no_difference [ "RetirementPlan.count", "RetirementPlan::Stream.count" ] do
      post preview_planning_setup_url, params: { setup: fields }
    end

    assert_response :success
    assert_select "turbo-frame#plan-setup-preview #plan-setup-figures"
    assert_select "[data-setup-outcome]"
    assert_select "[data-you-social-security]"

    post preview_planning_setup_url, params: { setup: fields, compact: "1" }
    assert_select "[data-setup-outcome]"
    assert_select "#plan-setup-figures", count: 0
  end

  test "the preview leaves out expenses until their screen is reached" do
    post preview_planning_setup_url, params: { setup: fields, before_spending: "1" }

    assert_response :success
    assert_select "[data-setup-outcome=income]"
    assert_select "#plan-setup-figures dt", 2
    assert_select "[data-chart-depleted]", 0

    # It is only about what is shown: the plan made has them.
    post planning_setup_url, params: { setup: fields, before_spending: "1" }
    assert @user.retirement_plans.sole.streams.exists?(kind: "expense", source: "manual")
  end

  test "the preview says when it needs spending" do
    accounts(:loan).destroy!
    post preview_planning_setup_url, params: { setup: { **fields, expenses: { unallocated: "0" } } }

    assert_response :success
    assert_select "turbo-frame#plan-setup-preview", text: /#{I18n.t("planning.setups.outcome.no_plan")}/
  end

  test "takes a partner and children, and marks them on the chart" do
    household = { **fields, with_partner: "1", partner: { name: "Sam", birth_year: 1990, salary: "50000", retirement_age: 62 }, children: { "0" => { name: "Robin", birth_year: 2020 } } }

    post preview_planning_setup_url, params: { setup: household }
    assert_response :success
    assert_select "[data-chart-marker^=moment-]", 2

    post planning_setup_url, params: { setup: household }
    plan = @user.retirement_plans.sole
    assert_equal [ "Robin turns 22", "Sam stops working" ], plan.custom_milestones.map(&:name).sort
    follow_redirect!
    assert_match "Salary (Sam)", response.body
  end

  test "bonuses default to percentages and count toward contributions for either earner" do
    get planning_setup_url
    %w[you partner].each do |person|
      assert_select "select[name='setup[#{person}][bonus_kind]'] option[selected][value=percent]"
      assert_select "input[name='setup[#{person}][include_bonus]'][checked]"
    end
  end

  test "asks for everyone's month of birth, which can be left blank" do
    get planning_setup_url
    assert_select "#setup_you_birth_chosen[data-moment-menu-target=button]"
    %w[you partner].each { |person| assert_select "input[name='setup[#{person}][birth_month]']:not([required])" }
    assert_select "input[name='setup[children][0][birth_month]']:not([required])"

    post planning_setup_url, params: { setup: { **fields(birth_month: "9"), with_partner: "1", partner: { birth_year: 1990, birth_month: "" }, children: { "0" => { birth_year: 2020, birth_month: "11" } } } }
    plan = @user.retirement_plans.sole
    assert_equal [ 9, nil, 11, Date.new(2046, 9, 1) ], [ plan.birth_month, plan.partner_birth_month, plan.children.first["birth_month"], plan.retirement_date ]
  end

  private
    def fields(**you)
      { tax_rate_percent: "20", expenses: { unallocated: "3000" }, you: { birth_year: 1986, work_status: "working", salary: "80000", retirement_age: 60, end_age: 90, **you } }
    end
end
