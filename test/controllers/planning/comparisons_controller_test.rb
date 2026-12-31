require "test_helper"

class Planning::ComparisonsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: [ @user, users(:family_member) ]).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(Date.current.year + 15, 1, 1), streams_seeded_on: Date.current)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000)
    sign_in @user
    ensure_tailwind_build
  end

  test "says what to do with only one plan" do
    get planning_comparison_url

    assert_response :success
    assert_select "#plan-comparison", count: 0
    assert_select "main a[href='#{planning_plans_path}']"
  end

  test "sets the main plan against the next one, with the difference" do
    copy = @plan.copy!(name: "Earlier", retirement_date: @plan.retirement_date - 5.years)

    get planning_comparison_url

    assert_select "select[name=first] option[selected][value='#{@plan.id}']"
    assert_select "select[name=second] option[selected][value='#{copy.id}']"
    assert_select "[data-comparison=retirement]", text: /5 years earlier/
    assert_select "#plan-comparison-chart [data-chart-compared]"
    assert_select "#plan-comparison-chart [data-chart-legend]", text: /Main plan.*Earlier/m
    assert_select "#plan-comparison-years tbody tr", count: @plan.birth_year + @plan.end_age - Date.current.year + 1
  end

  test "an open What If is set against its own plan" do
    copy = @plan.copy!(name: "Earlier")
    draft = copy.start_what_if!
    @user.select_retirement_plan(draft)

    get planning_comparison_url

    assert_select "select[name=first] option[selected][value='#{copy.id}']"
    assert_select "select[name=second] option[selected][value='#{draft.id}']"
  end

  test "a What If can be kept or discarded from here" do
    draft = @plan.start_what_if!

    get planning_comparison_url(first: @plan.id, second: draft.id)

    assert_select "#what-if [action='#{planning_plan_what_if_path(@plan)}']", count: 2
    assert_select "#what-if a[href*='#{planning_comparison_path}']", count: 0
    assert_select "#tried-strategy", count: 0
    assert_select "#plan-comparison-chart"

    get planning_comparison_url(first: @plan.id, second: @plan.copy!(name: "Kept").id)
    assert_select "#what-if", count: 0
  end

  test "a strategy being tried is named, led by its goal and charted by what it changes" do
    accounts(:investment).accountable.update!(subtype: "ira")
    @plan.update!(tax_by_bracket: true)
    draft = @plan.start_what_if!
    draft.update!(strategy_bracket: 12, strategy_converts: true)

    get planning_comparison_url(first: @plan.id, second: draft.id, goal: "taxes")

    assert_select "#tried-strategy h2", text: /up to the 12% bracket/
    assert_select "[data-strategy-headline]", text: /tax over the plan/
    assert_equal "taxes", css_select("[data-comparison]").first["data-comparison"]
    assert_select "[data-strategy-chart=taxes]"
    assert_select "#plan-comparison-chart", count: 0

    get planning_comparison_url(first: @plan.id, second: draft.id, goal: "estate", measure: "net_worth")
    assert_equal "net_estate", css_select("[data-comparison]").first["data-comparison"]
    assert_select "[data-strategy-chart=net_worth]"
  end

  test "names a plan that has nothing to project" do
    copy = @plan.copy!(name: "Unset", retirement_date: nil)

    get planning_comparison_url(first: @plan.id, second: copy.id)

    assert_response :success
    assert_select "#plan-comparison", text: /Nothing to project yet, so no figures: Unset/
  end
end
