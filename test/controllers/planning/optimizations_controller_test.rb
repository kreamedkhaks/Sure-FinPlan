require "test_helper"

class Planning::OptimizationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: [ @user, users(:family_member) ]).delete_all
    year = Date.current.year
    @plan = RetirementPlan.create!(user: @user, birth_year: year - 62, end_age: 80, retirement_date: Date.new(year, 1, 1), streams_seeded_on: Date.current, tax_by_bracket: true)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 40_000)
    accounts(:investment).accountable.update!(subtype: "ira")
    hold accounts(:depository) => 300_000, accounts(:investment) => 900_000
    sign_in @user
    ensure_tailwind_build
  end

  test "offers a goal, the search in a frame of its own, and a strategy to set by hand" do
    get planning_optimization_path

    assert_response :success
    assert_select "[aria-current=true]", text: I18n.t("planning.optimizations.show.goals.estate")
    assert_select "turbo-frame#optimizer-frame[src*='goal=estate']"
    assert_select "#own-strategy select[name='retirement_plan[strategy_bracket]']"
    assert_select "#plan-conversions", count: 0
  end

  test "offers health insurance's goal and limits only to a plan with some" do
    get planning_optimization_path(goal: "health")
    assert_select "[aria-current=true]", text: I18n.t("planning.optimizations.show.goals.estate")
    assert_select "a", text: I18n.t("planning.optimizations.show.goals.health"), count: 0
    assert_select "select[name='retirement_plan[strategy_subsidy_limit]']", count: 0

    @plan.streams.create!(kind: "expense", preset: "marketplace", name: "Insurance", annual_amount: 14_000, end_year: Date.current.year + 2)
    get planning_optimization_path(goal: "health")
    assert_select "[aria-current=true]", text: I18n.t("planning.optimizations.show.goals.health")
    assert_select "select[name='retirement_plan[strategy_subsidy_limit]']"
    assert_select "select[name='retirement_plan[strategy_surcharge_tier]']", count: 0

    patch planning_optimization_path(plan_id: @plan.id), params: { retirement_plan: { strategy_bracket: "12", strategy_converts: "1", strategy_subsidy_limit: "400" } }
    assert_equal 400, @plan.reload.what_if.strategy_subsidy_limit
  end

  test "says that the search goes by the brackets when the plan doesn't" do
    @plan.update!(tax_by_bracket: false)

    get planning_optimization_path
    assert_select "#optimizer-frame", count: 0
    assert_select "main", text: /#{I18n.t("planning.optimizations.show.needs_taxes")}/
  end

  test "sets the best strategies beside the plan as it is, and trying one opens a What If" do
    get results_planning_optimization_path(plan_id: @plan.id)

    assert_response :success
    assert_select "[data-strategy=current] form", count: 0
    settings = css_select("[data-strategy=best-1] input[name^='retirement_plan']").group_by { |input| input["name"] }.transform_values { |inputs| inputs.map { |input| input["value"] } }

    assert_no_changes -> { @plan.reload.attributes } do
      patch planning_optimization_path(plan_id: @plan.id, goal: "estate"), params: settings.to_h { |name, values| [ name, name.end_with?("[]") ? values : values.first ] }
    end
    draft = @plan.reload.what_if
    assert_redirected_to planning_comparison_path(first: @plan.id, second: draft.id, goal: "estate")
    assert_equal I18n.t("planning.optimizations.update.success"), flash[:notice]
    assert draft.tax_strategy(as_of: Date.current)

    [ planning_optimization_path(plan_id: draft.id), planning_flows_path(plan_id: draft.id), planning_accounts_path(plan_id: draft.id), planning_comparison_path(first: @plan.id, second: draft.id) ].each do |path|
      get path
      assert_response :success
    end
    get planning_optimization_path(plan_id: draft.id)
    assert_select "#plan-conversions"
  end

  test "the results stay while one of them is tried, against the plan's own strategy" do
    get results_planning_optimization_path(plan_id: @plan.id)
    before = figures_by_strategy
    try_strategy "best-1"
    draft = @plan.reload.what_if

    get results_planning_optimization_path(plan_id: draft.id)
    assert_equal before, figures_by_strategy
    assert_select "[data-strategy=current]", text: /Main plan's own strategy/
    assert_select "[data-strategy=best-1]", text: /#{I18n.t("retirement_plans.optimizer.trying")}/
    assert_select "[data-strategy=best-1] form, [data-strategy-card=best-1] form", count: 0
    assert_select "[data-strategy=best-2] form[action*='#{draft.id}']"
  end

  test "a strategy the search didn't come up with is listed while it is tried" do
    patch planning_optimization_path(plan_id: @plan.id, goal: "taxes"), params: { retirement_plan: { strategy_bracket: "35", strategy_converts: "1", conversions_until_age: "66" } }

    get results_planning_optimization_path(plan_id: @plan.reload.what_if.id, goal: "taxes")
    assert_select "[data-strategy=trying]", text: /35%.*66/m
    assert_select "#strategy-chart option[selected][value=trying]"
  end

  test "charts the best strategy's years against the plan, or the one asked for" do
    get results_planning_optimization_path(plan_id: @plan.id)
    assert_select "#strategy-chart [data-strategy-chart=taxes] [data-chart-compared]"
    assert_select "#strategy-chart option[selected][value=best-1]"

    get results_planning_optimization_path(plan_id: @plan.id, strategy: "best-2", measure: "estate")
    assert_select "#strategy-chart [data-strategy-chart=estate]"
    assert_select "#strategy-chart option[selected][value=best-2]"
  end

  test "has every strategy as a card with its button, for a phone" do
    get results_planning_optimization_path(plan_id: @plan.id)

    assert_equal css_select("[data-strategy]").map { |row| row["data-strategy"] }, css_select("[data-strategy-card]").map { |card| card["data-strategy-card"] }
    assert_select "[data-strategy-card=best-1] form button"
    assert_select "[data-strategy-card=current] form", count: 0
  end

  test "a strategy can be taken off again" do
    @plan.update!(strategy_bracket: 12, strategy_converts: true)

    get results_planning_optimization_path(plan_id: @plan.id)
    assert_select "[data-strategy=without] form"
  end

  test "a charted strategy says what it changes over the plan and which accounts pay" do
    get results_planning_optimization_path(plan_id: @plan.id)

    assert_select "#strategy-effects-figures [data-effect=total_tax]"
    assert_select "#strategy-effects-figures [data-effect=average_rate]", text: /%/
    assert_select "#strategy-effects-figures [data-effect=surcharges]", { count: 0 }, "has no insurance"
    assert_select "#strategy-effects-accounts [data-effect]", text: /Taken out of #{accounts(:investment).name}/
    assert_select "#strategy-effects-accounts [data-effect]", text: /Converted from #{accounts(:investment).name}/
  end

  test "a strategy can be switched off and on again, keeping its settings" do
    get planning_optimization_path(plan_id: @plan.id)
    assert_select "#strategy-switch", count: 0

    @plan.update!(strategy_bracket: 12, strategy_converts: true, strategy_gains_limit: true)
    get planning_optimization_path(plan_id: @plan.id)
    assert_select "#strategy-switch button", text: I18n.t("planning.optimizations.own.turn_off")

    patch planning_optimization_path(plan_id: @plan.id), params: { retirement_plan: { strategy_on: "false" } }
    draft = @plan.reload.what_if
    assert_equal [ 12, true, true, false ], draft.values_at(:strategy_bracket, :strategy_converts, :strategy_gains_limit, :strategy_on)
    assert @plan.strategy_on?

    get planning_optimization_path(plan_id: draft.id)
    assert_select "#strategy-switch button", text: I18n.t("planning.optimizations.own.turn_on")
    assert_select "#plan-conversions", count: 0
    assert_select "#own-strategy form input[name='retirement_plan[strategy_on]'][value=true]", { minimum: 1 }, "setting one by hand switches it on"
  end

  test "a strategy that can't be is refused, and opens nothing" do
    patch planning_optimization_path(plan_id: @plan.id), params: { retirement_plan: { strategy_bracket: "12", strategy_converts: "1", conversions_from_age: "70", conversions_until_age: "65" } }

    assert_response :unprocessable_entity
    assert_nil @plan.reload.what_if
  end

  test "is for users with preview access, and their own plans" do
    theirs = RetirementPlan.create!(user: users(:family_member), birth_year: 1980)
    patch planning_optimization_path(plan_id: theirs.id), params: { retirement_plan: { strategy_bracket: "12" } }
    assert_response :not_found

    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))
    get planning_optimization_path
    assert_redirected_to root_path
  end

  private
    def figures_by_strategy
      css_select("[data-strategy]").to_h { |row| [ row["data-strategy"], row.css("td.tabular-nums").map { |cell| cell.text.strip } ] }
    end

    def try_strategy(key)
      settings = css_select("[data-strategy=#{key}] input[name^='retirement_plan']").group_by { |input| input["name"] }.transform_values { |inputs| inputs.map { |input| input["value"] } }
      patch planning_optimization_path(plan_id: @plan.id), params: settings.to_h { |name, values| [ name, name.end_with?("[]") ? values : values.first ] }
    end

    def hold(amounts)
      amounts.each do |account, amount|
        account.balances.delete_all
        account.balances.create!(date: Date.current, currency: account.currency, balance: amount, start_cash_balance: amount, start_non_cash_balance: 0,
                                 cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
      end
    end
end
