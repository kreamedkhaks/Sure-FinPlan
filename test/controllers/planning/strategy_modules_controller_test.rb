require "test_helper"

class Planning::StrategyModulesControllerTest < ActionDispatch::IntegrationTest
  PAGES = Planning::StrategyModulesController::PAGES

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: [ @user, users(:family_member) ]).delete_all
    year = Date.current.year
    @plan = RetirementPlan.create!(user: @user, birth_year: year - 62, end_age: 80, retirement_date: Date.new(year, 1, 1), streams_seeded_on: Date.current, tax_by_bracket: true)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 40_000)
    @ira = accounts(:investment)
    @ira.accountable.update!(subtype: "ira")
    @old_ira, @brokerage = { "Old IRA" => "ira", "Brokerage" => "brokerage" }.map do |name, subtype|
      @user.family.accounts.create!(name: name, balance: 0, currency: "USD", owner: @user, accountable: Investment.new(subtype: subtype))
    end
    hold accounts(:depository) => 100_000, @ira => 600_000, @old_ira => 300_000, @brokerage => 400_000
    sign_in @user
    ensure_tailwind_build
  end

  test "each part of a strategy has its page under Optimize" do
    follow_strategy

    PAGES.each do |page, one|
      get path_to(page)

      assert_response :success
      assert_select "#planning-optimize a[aria-current=page]", text: I18n.t("layouts.application.nav.planning_#{page}")
      assert_select "#strategy-module[data-module=#{one}]"
      assert_select "#back-to-strategy[href^='#{planning_tax_strategy_path}']"
      assert_select "#module-settings-card[data-turbo-frame=drawer]", text: /To 22%/
      assert_select "#module-impact-0 [data-strategy-impact=taxes]"
      assert_select "#module-impact-1 [data-strategy-impact=net_legacy]"
      assert_select "turbo-frame#module-years [data-chart-legend]"
    end
    get planning_tax_strategy_path
    PAGES.each { |page, one| assert_select "a[data-strategy-module=#{one}][href^='#{path_to(page)}']" }
  end

  test "conversions show their years, their sources and what they change alone" do
    follow_strategy
    get planning_roth_conversions_path

    assert_select "#module-total", text: /\$/
    assert_select "#module-sources li", count: 2
    assert_select "#module-plan-chart [data-chart-legend] li", count: 2
    assert_select "#module-impact-0", text: /Your conversion plan .* taxes over the life of your plan/
    assert_select "#module-impact-0", text: /No conversions/
  end

  test "another figure and another view of the years come in their own frames" do
    follow_strategy
    get impact_planning_gain_harvesting_path(plan_id: @plan.id, place: 1, metric: "taxable_income")
    assert_select "turbo-frame#module-impact-1 [data-strategy-impact=taxable_income]", text: /Gain harvesting/

    PAGES.each do |page, one|
      RetirementPlans::StrategyYearsComponent::VIEWS.fetch(one).each do |view|
        get polymorphic_path([ :years, :planning, page.to_sym ], plan_id: @plan.id, view: view)
        assert_select "turbo-frame#module-years [data-years-view=#{view}] [data-planner-chart]"
        assert_select "turbo-frame#module-years [aria-current=true]", text: I18n.t("retirement_plans.strategy_years.#{view}.name")
      end
    end
  end

  test "its settings change only that part, in a What If" do
    follow_strategy
    get edit_planning_roth_conversions_path(plan_id: @plan.id), headers: { "Turbo-Frame" => "drawer" }
    assert_select "#module-settings input[type=checkbox][name='retirement_plan[conversions_account_ids][]']", count: 2
    assert_select "#module-settings [name='retirement_plan[harvests_yearly_cap]']", count: 0

    patch planning_roth_conversions_path(plan_id: @plan.id), params: {
      sources: "chosen", retirement_plan: { strategy_converts: "1", conversions_from_age: "64", conversions_yearly_cap: "20000", conversions_account_ids: [ @old_ira.id, accounts(:depository).id ], strategy_bracket: "35" }
    }

    assert_redirected_to planning_roth_conversions_path
    draft = @plan.reload.what_if
    assert_equal [ [ @old_ira.id ], 64, 20_000, 22, true ], draft.attributes.values_at(*%w[conversions_account_ids conversions_from_age conversions_yearly_cap strategy_bracket strategy_harvests])
    assert_empty @plan.conversions_account_ids
    follow_redirect!
    assert_select "#module-sources li", count: 1, text: /Old IRA/
    assert_select "#module-settings-card", text: /1 chosen account/

    patch planning_roth_conversions_path(plan_id: draft.id), params: { sources: "all", retirement_plan: { strategy_converts: "1" } }
    assert_empty draft.reload.conversions_account_ids
  end

  test "harvesting can stay in a gains bracket of its own" do
    follow_strategy
    get edit_planning_roth_conversions_path(plan_id: @plan.id)
    assert_select "[name='retirement_plan[harvests_gains_limit]']", count: 0
    get edit_planning_gain_harvesting_path(plan_id: @plan.id)
    assert_select "#module-settings select[name='retirement_plan[harvests_gains_limit]'] option", count: 3

    patch planning_gain_harvesting_path(plan_id: @plan.id), params: { retirement_plan: { strategy_harvests: "1", harvests_gains_limit: "0" } }
    follow_redirect!
    draft = @plan.reload.what_if
    assert_equal [ 0, nil ], [ draft.harvests_gains_limit, draft.strategy_gains_limit ]
    assert_select "#module-settings-card", text: /Harvests at 0%/

    patch planning_gain_harvesting_path(plan_id: draft.id), params: { retirement_plan: { strategy_harvests: "1", harvests_gains_limit: "" } }
    assert_nil draft.reload.harvests_gains_limit

    patch planning_gain_harvesting_path(plan_id: draft.id), params: { retirement_plan: { harvests_gains_limit: "20" } }
    assert_response :unprocessable_entity
  end

  test "choosing no account, or ages the wrong way round, is refused in place" do
    follow_strategy
    patch planning_gain_harvesting_path(plan_id: @plan.id), params: { sources: "chosen", retirement_plan: { strategy_harvests: "1" } }
    assert_response :unprocessable_entity
    assert_select "#module-settings", text: /#{I18n.t("planning.strategy_modules.edit.no_accounts")}/

    patch planning_drawdown_path(plan_id: @plan.id), params: { retirement_plan: { shields_from_age: "70", shields_until_age: "65" } }
    assert_response :unprocessable_entity
    assert_nil @plan.reload.what_if
  end

  test "a part that is off says so and moves nothing" do
    follow_strategy(strategy_harvests: false)
    get planning_gain_harvesting_path

    assert_select "#module-settings-card", text: /#{I18n.t("retirement_plans.strategy_module.module_off")}/
    assert_select "#module-plan", text: /No planned gains harvesting/
    assert_select "#module-plan-chart", count: 0
  end

  test "without a strategy the pages lead to one, and drawdown still has its order" do
    PAGES.each_key do |page|
      get path_to(page)
      assert_select "main a[href^='#{planning_tax_strategy_path}']", text: I18n.t("planning.tax_strategies.start.title")
      assert_select "#strategy-module", count: 0
    end
    get planning_drawdown_path
    assert_select "#withdrawal-order [role=listitem]", minimum: 3
    assert_select "[data-years-view=accounts]"

    @plan.update!(tax_by_bracket: false)
    get planning_drawdown_path
    assert_select "main", text: /#{I18n.t("planning.tax_strategies.show.needs_taxes")}/
    assert_select "#withdrawal-order"
  end

  test "is for users with preview access, and their own plans" do
    theirs = RetirementPlan.create!(user: users(:family_member), birth_year: 1980)
    patch planning_drawdown_path(plan_id: theirs.id), params: { retirement_plan: { strategy_shields: "1" } }
    assert_response :not_found

    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))
    get planning_drawdown_path
    assert_redirected_to root_path
  end

  test "a module's own window follows a milestone" do
    follow_strategy
    move = @plan.custom_milestones.create!(name: "Move", criteria_attributes: [ { subject: "year", operator: "in", year: Date.current.year + 4 } ])
    patch planning_roth_conversions_path(plan_id: @plan.id), params: { retirement_plan: { conversions_from_anchor: move.id, strategy_from_anchor: "retirement" } }

    draft = @plan.reload.what_if
    assert_equal({ "conversions_from" => draft.custom_milestones.sole.id }, draft.strategy_anchors)
  end

  private
    def path_to(page)
      polymorphic_path([ :planning, page.to_sym ])
    end

    def follow_strategy(**settings)
      @plan.update!(strategy_bracket: 22, strategy_converts: true, strategy_shields: true, strategy_harvests: true, **settings)
    end

    def hold(amounts)
      amounts.each do |account, amount|
        account.balances.delete_all
        account.balances.create!(date: Date.current, currency: account.currency, balance: amount, start_cash_balance: amount, start_non_cash_balance: 0,
                                 cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
      end
    end
end
