require "test_helper"

class Planning::TaxStrategiesControllerTest < ActionDispatch::IntegrationTest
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

  test "a plan without a strategy is offered three ways to one, under Optimize in the menu" do
    get planning_tax_strategy_path

    assert_response :success
    %w[new common optimize].each { |path| assert_select "#strategy-start a[href*='path=#{path}']" }
    assert_select "#planning-optimize a[aria-current=page]", text: I18n.t("layouts.application.nav.planning_tax_strategy")
    assert_select "#planning-steps a", text: I18n.t("layouts.application.nav.planning_optimize"), count: 0
  end

  test "the old address leads here" do
    get "/planning/optimization"
    assert_redirected_to "/planning/tax_strategy"
  end

  test "a new strategy asks for every target, limit and module" do
    get setup_planning_tax_strategy_path(path: "new")

    assert_response :success
    RetirementPlan::TaxStrategies::TARGETS.each_key { |target| assert_select "[data-step=target] button[data-value=#{target}]" }
    %w[strategy_bracket strategy_surcharge_tier strategy_subsidy_limit].zip([ 6, 5, 7 ]) { |name, count| assert_select "[data-step=define] select[name='retirement_plan[#{name}]'] option", count: count }
    assert_select "[data-step=define] input[name='retirement_plan[strategy_income_target]']"
    assert_select "[data-step=limits] [role=switch]", count: 4
    assert_select "[data-step=limits] select[name='retirement_plan[strategy_gains_limit]'] option", count: 2
    assert_select "[data-step=modules] input[type=checkbox][checked]", count: 3
  end

  test "creating one opens a What If that has nothing left of the last" do
    @plan.update!(strategy_bracket: 24, strategy_converts: true, conversions_until_age: 70)

    assert_no_changes -> { @plan.reload.attributes } do
      patch planning_tax_strategy_path(plan_id: @plan.id), params: { retirement_plan: { strategy_target: "income", strategy_income_target: "80000", strategy_harvests: "1", strategy_avoids_niit: "1" } }
    end

    draft = @plan.reload.what_if
    assert_redirected_to planning_tax_strategy_path
    assert_equal [ "income", 80_000, nil, false, true, true, nil ],
                 draft.attributes.values_at(*%w[strategy_target strategy_income_target strategy_bracket strategy_converts strategy_harvests strategy_avoids_niit conversions_until_age])
    follow_redirect!
    assert_select "#strategy-overview #strategy-summary", text: /Harvest to \$80,000/
    assert_select "#what-if"
  end

  test "every common strategy is listed, and choosing one is the whole answer" do
    get setup_planning_tax_strategy_path(path: "common")
    assert_equal RetirementPlan::CommonStrategies::ALL.keys, css_select("#common-strategies button[name=common]").map { |button| button["value"] }

    patch planning_tax_strategy_path(plan_id: @plan.id), params: { common: "cliff_1" }
    assert_equal [ "surcharge", 0, true, true ], @plan.reload.what_if.attributes.values_at(*%w[strategy_target strategy_surcharge_tier strategy_converts strategy_shields])
  end

  test "shows what a strategy changes against none, one figure at a time" do
    follow_strategy

    get planning_tax_strategy_path
    assert_response :success
    assert_select "[data-strategy-impact=taxes] [data-chart-compared]"
    assert_select "[data-strategy-impact=net_legacy]", text: /net legacy/
    assert_select "[data-strategy-module=converts]", text: /\$/
    assert_select "[data-strategy-module=harvests]", text: /Off/
    assert_select "#strategy-years th", text: I18n.t("tax_strategies.metrics.conversions.name")

    RetirementPlan::StrategyPath::METRICS.each_key do |metric|
      get impact_planning_tax_strategy_path(plan_id: @plan.id, place: 1, metric: metric)
      assert_select "turbo-frame#strategy-impact-1 [data-strategy-impact=#{metric}]"
    end
  end

  test "adds up what a strategy changes over the plan and which accounts pay" do
    follow_strategy
    get planning_tax_strategy_path

    assert_select "#strategy-effects-figures [data-effect=total_tax]"
    assert_select "#strategy-effects-figures [data-effect=surcharges]", { count: 0 }, "has no insurance"
    assert_select "#strategy-effects-accounts [data-effect]", text: /Converted from #{accounts(:investment).name}/
  end

  test "a page of the common strategies has its own heading" do
    get compare_planning_tax_strategy_path(plan_id: @plan.id)
    assert_select "h2", text: I18n.t("planning.tax_strategies.compare.title")
  end

  test "the old address of the optimizer leads here" do
    get "/planning/optimization"
    assert_redirected_to "/planning/tax_strategy"
  end

  test "says what a strategy does to the chance of success" do
    follow_strategy
    get chance_planning_tax_strategy_path(plan_id: @plan.id)

    assert_select "turbo-frame#strategy-chance dd", count: 2
  end

  test "a strategy switched off is kept, and changes nothing" do
    follow_strategy
    patch planning_tax_strategy_path(plan_id: @plan.id, editing: true), params: { retirement_plan: { strategy_on: "0" } }

    draft = @plan.reload.what_if
    assert_equal [ 12, false ], [ draft.strategy_bracket, draft.strategy_on ]
    assert_nil draft.tax_strategy(as_of: Date.current)
    get planning_tax_strategy_path(plan_id: draft.id)
    assert_select "#strategy-summary", text: /Convert to 12%.*Off/m
  end

  test "its settings open over the page, and one that can't be is refused there" do
    follow_strategy
    get edit_planning_tax_strategy_path(plan_id: @plan.id), headers: { "Turbo-Frame" => "drawer" }
    assert_select "#strategy-settings [name='retirement_plan[harvests_yearly_cap]']"
    RetirementPlan::StrategyWindows::FIELDS.each { |field| assert_select "#strategy-settings [name='retirement_plan[#{field}]']", count: 1 }

    patch planning_tax_strategy_path(plan_id: @plan.id, editing: true), params: { retirement_plan: { conversions_from_age: "70", conversions_until_age: "65" } }
    assert_response :unprocessable_entity
    assert_nil @plan.reload.what_if
  end

  test "a window can follow a milestone, in a What If with its own copy of it" do
    follow_strategy
    move = @plan.custom_milestones.create!(name: "Move", criteria_attributes: [ { subject: "year", operator: "in", year: Date.current.year + 4 } ])
    get edit_planning_tax_strategy_path(plan_id: @plan.id), headers: { "Turbo-Frame" => "drawer" }
    assert_select "#strategy-settings button[data-anchor='#{move.id}']", text: /Move/, count: RetirementPlan::StrategyWindows::ENDS.size * 2

    patch planning_tax_strategy_path(plan_id: @plan.id, editing: true),
          params: { retirement_plan: { conversions_from_anchor: move.id, conversions_from_year: "", conversions_until_anchor: "", conversions_until_year: (Date.current.year + 8).to_s, strategy_until_anchor: "retirement" } }
    draft = @plan.reload.what_if
    copy = draft.custom_milestones.sole
    assert_not_equal move, copy
    assert_equal [ copy.id, nil, 70, "retirement" ], [ draft.conversions_from_anchor, draft.conversions_from_age, draft.conversions_until_age, draft.strategy_until_anchor ]
    assert_empty @plan.strategy_anchors

    get planning_tax_strategy_path(plan_id: draft.id)
    assert_select "#strategy-overview", text: /Until retirement.*Converts from Move to age 70/m
  end

  test "another plan's milestone is refused" do
    follow_strategy
    other = RetirementPlan.create!(user: @user, main: false, name: "Other")
    theirs = other.custom_milestones.create!(name: "Theirs", criteria_attributes: [ { subject: "year", operator: "in", year: 2040 } ])
    patch planning_tax_strategy_path(plan_id: @plan.id, editing: true), params: { retirement_plan: { conversions_from_anchor: theirs.id } }

    assert_response :unprocessable_entity
    assert_nil @plan.reload.what_if
  end

  test "asks for a goal and a depth, and Medicare's goal only of a plan with some" do
    get setup_planning_tax_strategy_path(path: "optimize")
    assert_select "[data-step=goal] button", count: 5
    assert_select "[data-step=goal] button[data-value=surcharges]", count: 0
    assert_equal RetirementPlan::Optimizer::DEPTHS.keys, css_select("[data-step=depth] button[name=depth]").map { |button| button["value"] }

    @plan.streams.create!(kind: "expense", preset: "medicare", name: "Medicare", annual_amount: 3_000)
    get setup_planning_tax_strategy_path(path: "optimize")
    assert_select "[data-step=goal] button[data-value=surcharges]"
  end

  test "searches a part at a time, then ranks what beats no strategy" do
    get search_planning_tax_strategy_path(plan_id: @plan.id, goal: "estate", depth: "quick")
    assert_select "turbo-frame#strategy-results[src*='depth=quick']"

    get results_planning_tax_strategy_path(plan_id: @plan.id, goal: "estate", depth: "quick")
    parts = 0
    while css_select("[data-controller=frame-continue]").any?
      assert_operator parts += 1, :<, 60
      get css_select("[data-controller=frame-continue]").first["data-frame-continue-url-value"]
    end

    assert_select "#strategy-results-found [data-strategy-gain]", text: /\$/
    assert_select "#top-strategies [data-strategy]", minimum: 2
    assert_select "#strategy-winner-impact [data-strategy-impact=net_legacy]"
    settings = css_select("#strategy-winner input[name^='retirement_plan']").group_by { |input| input["name"] }.transform_values { |inputs| inputs.map { |input| input["value"] } }

    patch planning_tax_strategy_path(plan_id: @plan.id), params: settings.to_h { |name, values| [ name, name.end_with?("[]") ? values : values.first ] }
    draft = @plan.reload.what_if
    assert draft.tax_strategy(as_of: Date.current)

    [ planning_tax_strategy_path(plan_id: draft.id), planning_flows_path(plan_id: draft.id), planning_accounts_path(plan_id: draft.id), planning_comparison_path(first: @plan.id, second: draft.id) ].each do |path|
      get path
      assert_response :success
    end
    get results_planning_tax_strategy_path(plan_id: draft.id, goal: "estate", depth: "quick")
    assert_select "#strategy-winner", text: /#{I18n.t("retirement_plans.strategy_results.used")}/
  end

  test "sets the common strategies side by side and marks the best of each column" do
    get compare_planning_tax_strategy_path(plan_id: @plan.id)

    assert_equal [ "none", *RetirementPlan::CommonStrategies::ALL.keys ], css_select("#strategy-table [data-strategy]").map { |row| row["data-strategy"] }
    assert_select "#strategy-table .sr-only", text: I18n.t("retirement_plans.strategy_table.best"), minimum: 3
    assert_select "[data-strategy=none] form", count: 0
  end

  test "says that a strategy goes by the brackets when the plan doesn't" do
    @plan.update!(tax_by_bracket: false)

    get planning_tax_strategy_path
    assert_select "#strategy-start", count: 0
    assert_select "main", text: /#{I18n.t("planning.tax_strategies.show.needs_taxes")}/
  end

  test "is for users with preview access, and their own plans" do
    theirs = RetirementPlan.create!(user: users(:family_member), birth_year: 1980)
    patch planning_tax_strategy_path(plan_id: theirs.id), params: { retirement_plan: { strategy_bracket: "12" } }
    assert_response :not_found

    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))
    get planning_tax_strategy_path
    assert_redirected_to root_path
  end

  private
    def follow_strategy
      @plan.update!(strategy_bracket: 12, strategy_converts: true)
    end

    def hold(amounts)
      amounts.each do |account, amount|
        account.balances.delete_all
        account.balances.create!(date: Date.current, currency: account.currency, balance: amount, start_cash_balance: amount, start_non_cash_balance: 0,
                                 cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
      end
    end
end
