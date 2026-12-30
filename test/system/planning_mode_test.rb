require "application_system_test_case"

# Planning mode's critical path in a browser: into it from the top bar, an
# account switched out of the plan, and back to everyday mode.
class PlanningModeTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true), show_ai_sidebar: false)
    RetirementPlan.where(user: @user).delete_all
    sign_in @user
  end

  test "a user switches to planning, takes an account out of the plan and goes back" do
    visit root_path
    click_link I18n.t("layouts.application.mode_switch.planning"), exact: true
    assert_current_path planning_root_path

    click_link I18n.t("planning.overviews.show.see_accounts")
    account = accounts(:crypto)
    row = "[data-planning-account='#{account.id}']"
    assert_selector "#{row}[data-role='funds']"

    find("#{row} label[for='planning-account-#{account.id}-funds']").click
    assert_selector "#{row}[data-role='switched_off']"

    click_link I18n.t("layouts.application.mode_switch.everyday"), exact: true
    assert_current_path root_path
    assert_selector "nav a[href='#{transactions_path}']"
  end

  test "a user tries a What If, compares it and saves it as a new plan" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(Date.current.year + 15, 1, 1), streams_seeded_on: Date.current)
    plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000)
    visit planning_root_path

    within("#plan-bar") { click_button I18n.t("planning.plans.main") }
    click_button I18n.t("planning.plans.bar.try_what_if")
    assert_selector "#what-if"

    within("#what-if") { click_link I18n.t("planning.plans.bar.compare") }
    assert_selector "#plan-comparison"

    visit planning_root_path
    click_link I18n.t("planning.plans.bar.save_as")
    fill_in I18n.t("planning.plans.form.name"), with: "Earlier"
    click_button I18n.t("planning.plans.form.save")

    assert_no_selector "#what-if"
    assert_selector "#plan-bar", text: "Earlier"
    assert_equal "Earlier", RetirementPlan.selected_for(@user.reload).name
  end

  test "the menu goes through the plan's steps, and an expense added on its step stays there" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(Date.current.year + 15, 1, 1), streams_seeded_on: Date.current)
    plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000)
    visit planning_root_path

    within("#planning-steps") { click_link I18n.t("layouts.application.nav.planning_expenses") }
    assert_selector "#planning-steps a[aria-current=page]", text: I18n.t("layouts.application.nav.planning_expenses")
    click_link I18n.t("planning.sections.add.living")
    fill_in I18n.t("retirement_plans.streams.form.name"), with: "Travel"
    fill_in "retirement_plan_stream[amount]", with: "5000"
    click_button I18n.t("retirement_plans.streams.form.save")

    assert_selector "#plan-spending [data-section-item]", text: "Travel"
    assert_current_path planning_expenses_path

    find("#planning-steps > summary").click
    assert_no_link I18n.t("layouts.application.nav.planning_flows")
    visit planning_accounts_path
    assert_selector "#planning-steps > summary"
    assert_no_link I18n.t("layouts.application.nav.planning_flows")
  end

  test "on a phone the plan's steps are in a drop-down" do
    page.current_window.resize_to(390, 844)
    visit planning_income_path

    within("#planning-steps-menu") do
      find("button[aria-label='#{I18n.t("planning.sections.menu", name: I18n.t("layouts.application.nav.planning_income"))}']").click
      click_link I18n.t("layouts.application.nav.planning_flows")
    end
    assert_current_path planning_flows_path
  end

  test "on a phone one button switches modes" do
    page.current_window.resize_to(390, 844)
    visit root_path

    click_link I18n.t("layouts.application.mode_switch.to_planning")
    assert_current_path planning_root_path

    click_link I18n.t("layouts.application.mode_switch.to_everyday")
    assert_current_path root_path
  end

  test "pointing at a year on the projection shows its figures" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, end_age: 90, retirement_date: Date.new(Date.current.year + 15, 1, 1), streams_seeded_on: Date.current)
    plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000, source: "manual")
    visit planning_root_path

    find("[data-projection-chart-target='column'][data-year='#{Date.current.year + 20}']").hover
    assert_selector ".chart-tooltip", text: (Date.current.year + 20).to_s

    find("h1").hover
    assert_no_selector ".chart-tooltip"
  end
end
