require "application_system_test_case"

# The planner's critical paths in a browser: the settings modal, and a
# stream added from its own modal.
class RetirementPlansTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true), show_ai_sidebar: false)
    RetirementPlan.where(user: @user).delete_all
    sign_in @user
  end

  test "a user sets up a plan from the planner's settings" do
    visit retirement_plan_path

    assert_selector "[data-planner-needs='birth_year']"

    click_link I18n.t("retirement_plans.show.settings"), match: :first
    within("dialog") do
      fill_in "retirement_plan[birth_year]", with: "1985"
      find("input[name='retirement_plan[retirement_date]']").set(Date.new(2045, 1, 1))
      click_button I18n.t("retirement_plans.form.save")
    end

    assert_selector "#retirement-planner-table tr[data-year='2045'][data-retired]"
    assert_selector "[data-planner-outcome]"
  end

  # An unticked checkbox sends nothing, so unticking the last account must
  # still reach the server and return the plan to the default set.
  test "a user picks the accounts that fund the plan, then goes back to all of them" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), streams_seeded_on: Date.current)

    visit retirement_plan_path
    click_link I18n.t("retirement_plans.show.settings"), match: :first
    within("dialog") do
      check accounts(:investment).name
      click_button I18n.t("retirement_plans.form.save")
    end
    assert_no_selector "dialog[open]"
    assert_equal [ accounts(:investment).id ], plan.funding_links.reload.pluck(:account_id)

    click_link I18n.t("retirement_plans.show.settings"), match: :first
    within("dialog") do
      uncheck accounts(:investment).name
      click_button I18n.t("retirement_plans.form.save")
    end
    assert_no_selector "dialog[open]"
    assert_empty plan.funding_links.reload
  end

  # The browser's own checks would stop the value first, so they are switched
  # off to reach the server's refusal.
  test "a refused setting is shown in the modal, over the planner" do
    visit retirement_plan_path
    click_link I18n.t("retirement_plans.show.settings"), match: :first

    within("dialog") do
      page.execute_script("document.querySelector('dialog form').noValidate = true")
      fill_in "retirement_plan[end_age]", with: "30"
      click_button I18n.t("retirement_plans.form.save")
    end

    assert_selector "dialog input[name='retirement_plan[end_age]'][value='30']"
    assert_selector "h1", text: I18n.t("retirement_plans.show.title")
    assert_equal 90, RetirementPlan.find_by(user: @user)&.end_age || 90
  end

  test "a refused stream is shown in the modal, over the planner" do
    RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), streams_seeded_on: Date.current)
    visit retirement_plan_path
    click_link I18n.t("retirement_plans.show.add_spending"), match: :first

    within("dialog") do
      page.execute_script("document.querySelector('dialog form').noValidate = true")
      fill_in "retirement_plan_stream[name]", with: "Nothing"
      fill_in "retirement_plan_stream[amount]", with: "0"
      click_button I18n.t("retirement_plans.streams.form.save")
    end

    assert_selector "dialog input[name='retirement_plan_stream[name]'][value='Nothing']"
    assert_selector "h1", text: I18n.t("retirement_plans.show.title")
    assert_equal 0, RetirementPlan.find_by!(user: @user).streams.count
  end

  test "a user adds a pension from its own modal" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), streams_seeded_on: Date.current)
    # Spending to fund, without which the plan has no Monte Carlo run.
    plan.streams.create!(kind: "expense", name: "Living costs", annual_amount: 30_000)
    visit retirement_plan_path
    # The Monte Carlo section is a lazy frame: it loads once scrolled into view.
    scroll_to find("#retirement-plan-monte-carlo-frame")
    assert_selector "#retirement-plan-monte-carlo [data-success-rate]"

    click_link I18n.t("retirement_plans.show.add_income")
    within("dialog") do
      select I18n.t("retirement_plans.income_types.pension"), from: "retirement_plan_stream[income_type]"
      # A pension usually starts at retirement, so that is what it offers.
      assert_field "retirement_plan_stream[start_anchor]", with: "retirement"
      select I18n.t("retirement_plans.streams.form.in_a_year"), from: "retirement_plan_stream[start_anchor]"
      fill_in "retirement_plan_stream[name]", with: "Pension"
      fill_in "retirement_plan_stream[amount]", with: "12000"
      fill_in "retirement_plan_stream[start_year]", with: "2052"
      click_button I18n.t("retirement_plans.streams.form.save")
    end

    assert_selector "#retirement-plan-streams", text: "Pension"
    assert_equal 2052, RetirementPlan.find_by!(user: @user).streams.find_by!(name: "Pension").start_year
  end

  test "a salary added to a plan has it go by its own income" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), streams_seeded_on: Date.current)
    plan.streams.create!(kind: "expense", name: "Living costs", annual_amount: 30_000)
    visit retirement_plan_path

    click_link I18n.t("retirement_plans.show.add_income")
    within("dialog") do
      assert_text I18n.t("retirement_plans.streams.form.salary_switches_plan")
      fill_in "retirement_plan_stream[name]", with: "Main job"
      fill_in "retirement_plan_stream[amount]", with: "4000"
      select I18n.t("retirement_plans.streams.form.amount_periods.two_weeks"), from: "retirement_plan_stream[amount_period]"
      fill_in "retirement_plan_stream[tax_rate_percent]", with: "25"
      find("summary", text: /#{Regexp.escape(I18n.t("retirement_plans.streams.form.contributions"))}/i).click
      fill_in "retirement_plan_stream[contribution_rate_percent]", with: "6"
      fill_in "retirement_plan_stream[match_rate_percent]", with: "50"
      fill_in "retirement_plan_stream[match_up_to_percent]", with: "6"
      click_button I18n.t("retirement_plans.streams.form.save")
    end

    assert_selector "#retirement-plan-income", text: "Main job"
    assert_text I18n.t("retirement_plans.show.income_explainer.own")
    salary = plan.streams.find_by!(name: "Main job")
    assert_equal [ 104_000, true, "salary" ], [ salary.annual_amount, salary.end_at_retirement, salary.income_type ]
    assert_equal BigDecimal("0.03"), salary.employer_rate
    assert plan.reload.own_income?
  end

  test "a new plan is set up a step at a time" do
    visit planning_setup_path

    assert_no_text I18n.t("planning.setups.show.back")
    click_button I18n.t("planning.setups.show.next")
    assert_text I18n.t("planning.setups.show.name_heading")
    fill_in "setup[birth_year]", with: "1985"
    click_button I18n.t("planning.setups.show.next")

    assert_text I18n.t("planning.setups.show.income_heading")
    fill_in "setup[incomes_attributes][0][amount]", with: "80000"
    fill_in "setup[incomes_attributes][0][tax_rate_percent]", with: "25"
    click_button I18n.t("planning.setups.show.add_income")
    within all("[data-plan-setup-target='income']").last do
      select I18n.t("retirement_plans.income_types.one_time"), from: I18n.t("retirement_plans.streams.form.income_type")
      assert_no_field I18n.t("retirement_plans.streams.form.earner")
      fill_in I18n.t("planning.setups.show.amount"), with: "5000"
      fill_in I18n.t("retirement_plans.streams.form.tax_rate"), with: "0"
      fill_in I18n.t("planning.setups.show.at_age"), with: "50"
    end
    click_button I18n.t("planning.setups.show.next")

    fill_in "setup[monthly_spending]", with: "3000"
    click_button I18n.t("planning.setups.show.next")

    fill_in "setup[retirement_age]", with: "60"
    assert_selector "#plan-setup-figures"
    click_button I18n.t("planning.setups.show.next")
    assert_selector "#plan-setup-preview [data-planner-outcome]"
    assert_empty @user.retirement_plans.reload

    click_button I18n.t("planning.setups.show.create")
    assert_selector "#planning-retirement [data-planner-outcome]"

    plan = @user.retirement_plans.reload.sole
    assert_equal [ 1985, Date.new(2045, 1, 1), true ], [ plan.birth_year, plan.retirement_date, plan.own_income? ]
    assert_equal [ 80_000, 2035 ], [ plan.streams.find_by!(income_type: "salary").annual_amount, plan.streams.find_by!(kind: "one_off_income").start_year ]
  end

  test "a plan set up without income says so rather than being asked again" do
    visit planning_setup_path
    fill_in "setup[birth_year]", with: "1960"
    click_button I18n.t("planning.setups.show.next")
    click_button I18n.t("planning.setups.show.remove")
    click_button I18n.t("planning.setups.show.next")
    assert_text I18n.t("planning.setups.show.income_missing")

    check I18n.t("planning.setups.show.no_income")
    click_button I18n.t("planning.setups.show.next")
    assert_text I18n.t("planning.setups.show.spending_heading")
  end
end
