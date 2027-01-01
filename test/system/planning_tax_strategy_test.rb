require "application_system_test_case"

# Setting up a tax strategy each of the three ways, in a browser.
class PlanningTaxStrategyTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true), show_ai_sidebar: false)
    RetirementPlan.where(user: @user).delete_all
    year = Date.current.year
    @plan = RetirementPlan.create!(user: @user, birth_year: year - 62, end_age: 80, retirement_date: Date.new(year, 1, 1), streams_seeded_on: Date.current, tax_by_bracket: true)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 40_000, source: "manual")
    accounts(:investment).accountable.update!(subtype: "ira")
    { accounts(:depository) => 300_000, accounts(:investment) => 900_000 }.each do |account, amount|
      account.balances.delete_all
      account.balances.create!(date: Date.current, currency: account.currency, balance: amount, start_cash_balance: amount, start_non_cash_balance: 0,
                               cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
    end
    sign_in @user
  end

  test "a user builds a strategy step by step, and can go back" do
    visit planning_tax_strategy_path
    click_link text: I18n.t("planning.tax_strategies.start.new")

    click_button text: I18n.t("tax_strategies.targets.income.name")
    assert_field "retirement_plan[strategy_income_target]"
    assert_no_field "retirement_plan[strategy_bracket]"
    click_button I18n.t("planning.tax_strategies.setup.back")
    click_button text: I18n.t("tax_strategies.targets.bracket.name")
    select_bracket 22
    click_button I18n.t("planning.tax_strategies.setup.continue")

    find("label[for='strategy-limit-surcharge']").click
    click_button I18n.t("planning.tax_strategies.setup.continue")
    click_button I18n.t("planning.tax_strategies.setup.create")

    assert_selector "#strategy-overview", wait: 30
    draft = @plan.reload.what_if
    assert_equal [ 22, 0, nil, true ], [ draft.strategy_bracket, draft.strategy_surcharge_tier, draft.strategy_subsidy_limit, draft.strategy_converts ]
    assert_nil @plan.strategy_bracket
    assert_button I18n.t("planning.plans.bar.keep")
  end

  test "a user searches for the best strategy and applies it" do
    visit planning_tax_strategy_path
    click_link text: I18n.t("planning.tax_strategies.start.optimize")
    click_button text: I18n.t("tax_strategies.goals.estate.name")
    click_button text: I18n.t("tax_strategies.depths.quick.name")
    assert_selector "#strategy-results-found", wait: 60

    first(:button, I18n.t("retirement_plans.strategy_results.apply")).click
    assert_selector "#strategy-overview", wait: 30
    assert_predicate @plan.reload.what_if, :tax_strategy?
    assert_not @plan.tax_strategy?
  end

  test "a user picks the accounts conversions draw on, from their own page" do
    @plan.update!(strategy_bracket: 12, strategy_converts: true)
    visit planning_tax_strategy_path
    find("[data-strategy-module=converts]").click
    assert_selector "#strategy-module[data-module=converts]", wait: 30
    find("#module-years a", text: I18n.t("retirement_plans.strategy_years.rates.name")).click
    assert_selector "#module-years [data-years-view=rates]", wait: 30

    find("#module-settings-card").click
    assert_no_field "source-#{accounts(:investment).id}"
    select I18n.t("planning.strategy_modules.edit.chosen"), from: "sources"
    check "source-#{accounts(:investment).id}"
    within("#module-settings") { click_button I18n.t("planning.tax_strategies.edit.save") }

    assert_selector "#module-settings-card", text: "1 chosen account", wait: 30
    assert_equal [ accounts(:investment).id ], @plan.reload.what_if.conversions_account_ids
  end

  test "conversions follow a milestone, and a year takes its place" do
    year = Date.current.year
    @plan.update!(strategy_bracket: 12, strategy_converts: true)
    @plan.custom_milestones.create!(name: "Move", criteria_attributes: [ { subject: "year", operator: "in", year: year + 4 } ])
    visit planning_roth_conversions_path
    find("#module-settings-card").click
    find("#conversions_from_chosen").click
    find("button[data-anchor]", text: "Move").click
    assert_selector "#conversions_from_chosen", text: "Move"
    find("#conversions_until_chosen").click
    fill_in I18n.t("planning.moment.search"), with: "70"
    send_keys :enter
    assert_selector "#conversions_until_chosen", text: (year + 8).to_s
    within("#module-settings") { click_button I18n.t("planning.tax_strategies.edit.save") }

    assert_selector "#module-settings-card", text: "Converts from Move to age 70", wait: 30
    draft = @plan.reload.what_if
    assert_equal [ draft.custom_milestones.sole.id, 70 ], [ draft.conversions_from_anchor, draft.conversions_until_age ]

    find("#module-settings-card").click
    find("#conversions_from_chosen").click
    fill_in I18n.t("planning.moment.search"), with: (year + 2).to_s
    send_keys :enter
    within("#module-settings") { click_button I18n.t("planning.tax_strategies.edit.save") }
    assert_selector "#module-settings-card", text: "Converts from 64 to 70", wait: 30
    assert_empty draft.reload.strategy_anchors
  end

  test "another figure changes one chart and leaves the other" do
    @plan.update!(strategy_bracket: 12, strategy_converts: true)
    visit planning_tax_strategy_path
    within("#strategy-impact-0") do
      find("button[aria-haspopup]").click
      click_link I18n.t("tax_strategies.metrics.net_worth.name")
      assert_selector "[data-strategy-impact=net_worth]", wait: 30
    end
    assert_selector "#strategy-impact-1", text: /leave behind/
  end

  test "on a phone every step fits the screen" do
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 390, height: 844, deviceScaleFactor: 1, mobile: true)
    visit setup_planning_tax_strategy_path(path: "new")
    row = find_button(text: I18n.t("tax_strategies.targets.bracket.name")).native.rect
    assert_operator row.x + row.width, :<=, 390
    assert_equal 0, evaluate_script("document.querySelector('main').scrollWidth - document.querySelector('main').clientWidth")
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  private
    def select_bracket(rate)
      find("select[name='retirement_plan[strategy_bracket]'] option[value='#{rate}']", visible: :all).select_option
    end
end
