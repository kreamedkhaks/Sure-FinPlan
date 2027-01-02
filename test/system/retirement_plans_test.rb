require "application_system_test_case"
require "support/planning_moments_helper"

# The planner's critical paths in a browser: the panel of inputs, a stream added
# beside its chart, and setting up a new plan.
class RetirementPlansTest < ApplicationSystemTestCase
  include PlanningMomentsHelper

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true), show_ai_sidebar: false)
    RetirementPlan.where(user: @user).delete_all
    sign_in @user
  end

  test "a user sets up a plan from the panel beside the planner" do
    visit retirement_plan_path
    assert_selector "[data-planner-needs='birth_year']"

    fill_in_number "retirement_plan_birth_year", "1985"
    fill_in_number "retirement_plan_retirement_age", "60"
    assert_text I18n.t("retirement_plans.planner.needs.first_save")
    click_button keep

    assert_text I18n.t("retirement_plans.update.success")
    assert_equal [ 1985, Date.new(2045, 1, 1) ], RetirementPlan.find_by!(user: @user).values_at(:birth_year, :retirement_date)
  end

  test "a user opens a year of the chart month by month" do
    plan_with_spending
    visit retirement_plan_path
    assert_selector "[data-chart-range]", visible: :all

    find("[data-projection-chart-target='column'][data-year='2050']").click
    within "dialog" do
      assert_selector "#plan-months-of-year[data-year='2050'] tbody tr", count: 12
      click_link I18n.t("retirement_plans.months.next", year: 2051)
      assert_selector "#plan-months-of-year[data-year='2051']"
    end
  end

  test "changes are drawn at once, can be undone, and are saved only when kept" do
    plan = plan_with_spending
    visit retirement_plan_path
    assert_retires_at 60
    assert_no_button keep

    fill_in_number "retirement_plan_retirement_age", "57"
    assert_retires_at 57
    assert_selector "[data-chart-compared]"
    assert_button I18n.t("retirement_plans.inputs.put_back", value: 60)
    fill_in_number "main_retirement_plan_expected_annual_return_percent", "7"

    assert_field "main_retirement_plan_expected_annual_return_percent", with: "7%"
    click_button I18n.t("retirement_plans.inputs.undo"), exact: true
    assert_field "main_retirement_plan_expected_annual_return_percent", with: "5%"
    assert_field "retirement_plan_retirement_age", with: "57"

    # Not saved, but still there after a reload.
    assert_equal 60, plan.reload.retirement_age
    visit retirement_plan_path
    assert_retires_at 57
    click_button keep
    assert_text I18n.t("retirement_plans.update.success")
    assert_no_button keep
    assert_equal 57, plan.reload.retirement_age

    fill_in_number "retirement_plan_retirement_age", "62"
    assert_retires_at 62
    click_button I18n.t("retirement_plans.inputs.undo_all")
    assert_retires_at 57
    assert_no_selector "[data-chart-compared]"
    assert_no_button keep
  end

  test "a type left blank follows the plan's growth" do
    plan_with_spending
    visit planning_growth_path
    fill_in_number "retirement_plan_expected_annual_return_percent", "7"
    assert_selector "#retirement_plan_crypto_growth_rate_percent[placeholder='7%']", visible: :all
    assert_selector "[data-chart-compared]"
    click_button keep
    assert_text I18n.t("retirement_plans.update.success")
    assert_current_path planning_growth_path
  end

  test "a home's growth and costs are set in its panel, and the planner lists them" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), own_income: true, streams_seeded_on: Date.current)
    home = accounts(:property)

    visit retirement_plan_path(tab: "spending")
    click_link I18n.t("retirement_plans.show.add_home_costs")
    within("#plan-home-form") do
      fill_in "retirement_plan_home[growth_rate_percent]", with: "4"
      find("[data-step=costs] > summary").click
      within("[data-home-cost='property_tax']") do
        fill_in "retirement_plan_home[property_tax]", with: "1.2"
        assert_text "$550 a month"
        find("[data-unit='money']").click
        assert_field "retirement_plan_home[property_tax]", with: "550"
        assert_text "1.2% of its value a year"
        find("[data-unit='percent']").click
        assert_field "retirement_plan_home[property_tax]", with: "1.2"
        find("[data-unit='money']").click
        fill_in "retirement_plan_home[property_tax]", with: "500"
      end
      click_button I18n.t("planning.panel.add")
    end

    assert_current_path planning_assets_path
    visit retirement_plan_path(tab: "spending")
    assert_selector "[data-follows-home]", count: 2
    assert_equal [ 6_000, BigDecimal("0.04") ], [ plan.streams.find_by(home_cost: "property_tax").annual_amount, plan.home_growth_rate(home.id) ]

    # A new amount takes the place of the share of its value.
    upkeep = plan.streams.find_by!(home_cost: "upkeep")
    line = find("[data-stream-id='#{upkeep.id}']")
    line.find("summary").click
    assert_no_field "stream_#{upkeep.id}_growth_rate_percent"
    fill_in_number "stream_#{upkeep.id}_amount", "700"
    assert_selector "[data-follows-home]", count: 1
    click_button keep
    assert_text I18n.t("retirement_plans.update.success")
    assert_equal [ 8_400, nil ], upkeep.reload.values_at(:annual_amount, :home_rate)

    find("[data-stream-id='#{upkeep.id}'] summary").click unless page.has_link?(I18n.t("retirement_plans.show.edit_home"), wait: 1)
    click_link I18n.t("retirement_plans.show.edit_home"), match: :first
    assert_selector "#plan-home-form [data-plan-panel-target=step][data-step=costs]"
  end

  test "the retirement marker is moved by dragging it and by the arrow keys" do
    plan_with_spending
    visit retirement_plan_path
    assert_retires_at 60
    # The chart comes again with its range, in place of the one it opens with.
    assert_selector "#retirement-planner-chart-frame[complete]"

    year = find("[data-projection-chart-target='column'][data-year='2050']").rect
    handle = find("[role=slider][data-chart-marker]")
    from = handle.rect
    page.driver.browser.action.click_and_hold(handle.native).move_by((year.x + year.width / 2 - from.x - from.width / 2).round, 0).release.perform
    assert_retires_at 65
    assert_field "retirement_plan_retirement_age", with: "65"

    # It keeps the focus while the chart is drawn again under it.
    2.times do |step|
      assert_selector "[role=slider][data-chart-marker]:focus"
      page.driver.browser.switch_to.active_element.send_keys(:arrow_left)
      assert_retires_at 64 - step
    end
    click_button I18n.t("retirement_plans.inputs.undo_all")
    assert_retires_at 60
  end

  test "a line's numbers are changed where it is listed" do
    plan = plan_with_spending
    line = plan.streams.sole
    visit retirement_plan_path(tab: "spending")

    find("[data-stream-id] summary").click
    fill_in_number "stream_#{line.id}_growth_rate_percent", "-1"
    fill_in_number "stream_#{line.id}_amount", "36000"
    assert_selector "[data-stream-id] summary", text: "$36,000"
    assert_selector "[data-stream-id] summary", text: "inflation − 1%"
    click_button keep

    assert_text I18n.t("retirement_plans.update.success")
    assert_selector "[role=tab][aria-selected=true]", text: I18n.t("retirement_plans.inputs.tabs.spending")
    assert_equal [ 36_000, BigDecimal("-0.01") ], line.reload.values_at(:annual_amount, :growth_rate)
  end

  test "a line's dates are chosen where it is listed, and its years dragged" do
    plan = plan_with_spending
    line = plan.streams.sole
    year = Date.current.year
    visit retirement_plan_path(tab: "spending")
    find("[data-stream-id] summary").click
    assert_no_selector "#stream_#{line.id}_start_year"

    find("#streams_#{line.id}_start_chosen").click
    pick_month year: year + 3, month: "May"
    assert_selector "#streams_#{line.id}_start_chosen", text: "May #{year + 3}"
    fill_in_number "stream_#{line.id}_start_year", (year + 4).to_s
    assert_selector "#streams_#{line.id}_start_chosen", text: "May #{year + 4}"
    find("#streams_#{line.id}_end_chosen").click
    pick_month year: year + 8, month: "June"
    assert_selector "#streams_#{line.id}_end_chosen", text: "Jun #{year + 8}"
    assert_selector "#streams_#{line.id}_start_chosen", text: "May #{year + 4}"
    click_button I18n.t("retirement_plans.inputs.undo"), exact: true
    assert_selector "#streams_#{line.id}_end_chosen", text: "Dec #{year + 8}"
    click_button I18n.t("retirement_plans.inputs.undo"), exact: true
    assert_selector "#streams_#{line.id}_end_chosen", text: I18n.t("retirement_plans.streams.form.end_year_placeholder")
    find("#streams_#{line.id}_end_chosen").click
    choose_moment I18n.t("planning.milestones.retirement")
    assert_selector "#streams_#{line.id}_end_chosen", text: I18n.t("planning.milestones.retirement")

    click_button I18n.t("retirement_plans.inputs.undo"), exact: true
    assert_selector "#streams_#{line.id}_end_chosen", text: I18n.t("retirement_plans.streams.form.end_year_placeholder")
    find("#streams_#{line.id}_end_chosen").click
    choose_moment I18n.t("planning.milestones.retirement")
    click_button keep

    assert_text I18n.t("retirement_plans.update.success")
    assert_equal [ year + 4, 5, [ "retirement", "until", 0 ] ], [ *line.reload.values_at(:start_year, :start_month), line.end_link ]
  end

  test "a refused change is still in the panel, with what is wrong" do
    plan = plan_with_spending
    visit retirement_plan_path(tab: "income")

    find("summary", text: I18n.t("retirement_plans.inputs.groups.part_time")).click
    fill_in "retirement_plan[part_time_share_percent]", with: "50"
    assert_selector "[data-input-errors]"
    click_button keep

    # The page came back from the save, with its own address.
    assert_selector "[data-input-errors]"
    assert_button keep
    assert_equal "50", find_field("retirement_plan[part_time_share_percent]", visible: :all).value
    assert_nil plan.reload.part_time_share
  end

  test "a user adds a pension in a dialog, where Escape closes only its menu" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), streams_seeded_on: Date.current)
    # Spending to fund, without which the plan has no Monte Carlo run.
    plan.streams.create!(kind: "expense", name: "Living costs", annual_amount: 30_000)
    visit planning_chance_path
    # The Monte Carlo section is a lazy frame: it loads once scrolled into view.
    scroll_to find("#retirement-plan-monte-carlo-frame")
    assert_selector "#retirement-plan-monte-carlo #retirement-plan-heatmap"

    visit retirement_plan_path
    click_button I18n.t("retirement_plans.inputs.tabs.income")
    click_link I18n.t("retirement_plans.show.add_income")
    find("[data-preset=pension]").click
    within("#plan-line-form") do
      fill_in "retirement_plan_stream[amount]", with: "12000"
      find("[data-step=time] > summary").click
      # A pension usually starts at retirement, so that is what it offers.
      assert_selector "#retirement_plan_stream_start_chosen", text: I18n.t("planning.milestones.retirement")
      find("#retirement_plan_stream_start_chosen").click
      pick_month year: 2052, month: "January"
      click_button I18n.t("planning.panel.add")
    end

    assert_selector "#plan-income [data-section-item]", text: "Pension"
    assert_equal 2052, RetirementPlan.find_by!(user: @user).streams.find_by!(name: "Pension").start_year
  end

  test "a salary added to a plan has it go by its own income" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), streams_seeded_on: Date.current)
    plan.streams.create!(kind: "expense", name: "Living costs", annual_amount: 30_000)
    workplace = families(:dylan_family).accounts.create!(name: "Workplace 401(k)", currency: "USD", balance: 50_000, accountable: Investment.new(subtype: "401k"), owner: @user)
    visit retirement_plan_path

    click_button I18n.t("retirement_plans.inputs.tabs.income")
    click_link I18n.t("retirement_plans.show.add_income")
    find("[data-preset=salary]").click
    within("#plan-line-form") do
      assert_text I18n.t("retirement_plans.streams.form.salary_switches_plan")
      fill_in "retirement_plan_stream[name]", with: "Main job"
      fill_in "retirement_plan_stream[amount]", with: "4000"
      select I18n.t("retirement_plans.streams.form.frequencies.two_weeks"), from: "retirement_plan_stream[frequency]"
      find("[data-step=tax] > summary").click
      fill_in "retirement_plan_stream[tax_rate_percent]", with: "25"
      find("[data-step=contributions] > summary").click
      add_contribution_to "Workplace 401(k)"
      within("[data-contribution-form-target=contribution]") do
        assert_text I18n.t("retirement_plans.streams.form.contribution.funding_hints.always")
        assert_text "25,500"
        find("[name$='[own_rate_percent]']").set("6")
        find("[name$='[employer_rate_percent]']").set("3")
      end
      # One that is taken out again before saving leaves nothing behind.
      add_contribution_to "Workplace 401(k)"
      assert_selector "[data-contribution-form-target=contribution]", count: 2
      all("[data-contribution-form-target=contribution]").last.click_button I18n.t("retirement_plans.streams.form.contribution.remove")
      assert_selector "[data-contribution-form-target=contribution]", count: 1
      click_button I18n.t("planning.panel.add")
    end

    assert_selector "#plan-income [data-section-item]", text: "Main job"
    visit retirement_plan_path(tab: "income")
    assert_text I18n.t("retirement_plans.show.income_explainer.own")
    salary = plan.streams.find_by!(name: "Main job")
    assert_equal [ 104_000, true, "salary" ], [ salary.annual_amount, salary.end_at_retirement, salary.income_type ]
    assert_equal [ [ workplace.id, "always", "us", BigDecimal("0.06"), BigDecimal("0.03") ] ],
                 salary.contributions.pluck(:account_id, :funding, :limit_kind, :own_rate, :employer_rate)
    assert plan.reload.own_income?
  end

  test "expenses come filled in for someone who rents and has no budget" do
    Budget.destroy_all
    accounts(:property).update!(subtype: "investment_property")
    visit planning_setup_path
    choose_birth "you", 1985
    click_button I18n.t("planning.setups.show.continue")
    click_button I18n.t("planning.setups.steps.work.working_html")
    2.times { click_button I18n.t("planning.setups.show.continue") }
    assert_text I18n.t("planning.setups.steps.growth.real.gain", rate: "3.9%")
    fill_in "setup_inflation_percent", with: "2"
    assert_text I18n.t("planning.setups.steps.growth.real.gain", rate: "4.9%")
    2.times { click_button I18n.t("planning.setups.show.continue") }

    assert_selector "[data-spending-basis='typical']"
    typical = RetirementPlan::Setup::Expenses::TYPICAL.except(:home_upkeep).transform_values(&:first)
    total = typical.values.sum
    assert_total total
    fill_in "setup_expenses_rent", with: (typical[:rent] + 500).to_s
    assert_total total + 500

    # A figure past the end of the scale takes the numbers under it along.
    fill_in "setup_expenses_other", with: "5000"
    assert_equal "6K", find("#setup_expenses_other").ancestor("[data-controller]", match: :first).all("[data-value]").last.text
    fill_in "setup_expenses_other", with: typical[:other].to_s

    # Figures that come back while someone types leave their box alone.
    box = find("#setup_expenses_health")
    box.click
    box.send_keys [ (RUBY_PLATFORM.include?("darwin") ? :command : :control), "a" ], "5"
    total += 500 - typical[:health] + 5
    assert_total total
    assert_equal "5", box.value

    # The answers outlast a reload too.
    visit planning_setup_path
    assert_total total
    click_button I18n.t("planning.setups.show.continue")
    click_button I18n.t("planning.setups.show.create")
    assert_text I18n.t("planning.setups.ready.title")

    names = @user.retirement_plans.reload.sole.streams.where(kind: "expense", source: "manual").pluck(:name)
    assert_equal typical.keys.map { |name| I18n.t("planning.setups.expenses.#{name}.label") }.sort, names.sort
  end

  test "no work card is chosen until one is, and the choice is kept" do
    chosen = "[data-plan-setup-target='workChoice'][aria-pressed='true']"
    visit planning_setup_path
    choose_birth "you", 1985
    click_button I18n.t("planning.setups.show.continue")
    assert_text I18n.t("planning.setups.steps.work.title.one")
    assert_no_selector chosen
    assert_no_button I18n.t("planning.setups.show.continue")

    click_button I18n.t("planning.setups.steps.work.retired_html")
    assert_text I18n.t("planning.setups.steps.taxes.title")
    click_button I18n.t("planning.setups.show.back")
    assert_selector chosen, count: 1, text: I18n.t("planning.setups.steps.work.retired_html")
    click_button I18n.t("planning.setups.show.continue")
    assert_text I18n.t("planning.setups.steps.taxes.title")

    # A partner added later has not been asked yet.
    2.times { click_button I18n.t("planning.setups.show.back") }
    click_button I18n.t("planning.setups.steps.people.add_partner")
    choose_birth "partner", 1988
    click_button I18n.t("planning.setups.show.continue")
    assert_text I18n.t("planning.setups.steps.work.title.two")
    assert_no_selector chosen
    click_button I18n.t("planning.setups.steps.work.both_html")
    assert_text I18n.t("planning.setups.steps.taxes.title")
  end

  test "a new plan is set up a screen at a time" do
    visit planning_setup_path

    # The year of birth is the one thing with no estimate.
    click_button I18n.t("planning.setups.show.continue")
    assert_text I18n.t("planning.setups.steps.people.title")
    choose_birth "you", 1985
    click_button I18n.t("planning.setups.show.continue")

    # Choosing how they work is the answer, and moves on.
    click_button I18n.t("planning.setups.steps.work.working_html")
    assert_text I18n.t("planning.setups.steps.taxes.title")
    fill_in_slider :tax_rate_percent, "25"
    click_button I18n.t("planning.setups.show.continue")

    assert_text I18n.t("planning.setups.steps.have.title")
    # No expenses anywhere until the screen that asks about them.
    assert_selector "#plan-setup-preview [data-setup-outcome='income']"
    assert_no_text I18n.t("planning.setups.figures.spending")
    click_button I18n.t("planning.setups.show.continue")
    assert_text I18n.t("planning.setups.steps.growth.title")
    click_button I18n.t("planning.setups.show.continue")

    fill_in_slider :you_salary, "80,000"
    assert_select "setup[you][bonus_kind]", selected: I18n.t("planning.bonus.percent")
    fill_in "setup[you][bonus]", with: "6.25"
    assert_selector "[data-estimate-of='you_social_security']", text: "$2,911/mo"
    click_button I18n.t("planning.setups.show.continue")

    assert_selector "[data-spending-basis]"
    assert_text I18n.t("planning.setups.figures.spending")
    fill_in "setup_expenses_unallocated", with: "3000"
    assert_selector "#plan-setup-figures"

    # Answers outlast a reload, at the same screen.
    visit planning_setup_path
    assert_text I18n.t("planning.setups.steps.spending.title")
    click_button I18n.t("planning.setups.show.continue")
    fill_in_slider :you_retirement_age, "60"
    assert_text "In 2045"
    assert_empty @user.retirement_plans.reload

    click_button I18n.t("planning.setups.show.create")
    assert_text I18n.t("planning.setups.ready.title")
    fill_in I18n.t("planning.setups.ready.name"), with: "Ours"
    click_button I18n.t("planning.setups.ready.open")
    assert_selector "#planning-retirement [data-planner-chart]"

    plan = @user.retirement_plans.reload.sole
    assert_equal [ "Ours", 1985, Date.new(2045, 1, 1) ], [ plan.name, plan.birth_year, plan.retirement_date ]
    pay = plan.streams.find_by!(income_type: "salary")
    assert_equal [ 80_000, 5_000, 36_000 ], [ pay.annual_amount, pay.annual_bonus, plan.streams.find_by!(source: "manual", kind: "expense").annual_amount ]

    # What was typed for this plan is gone with it, and the next one starts
    # from what was saved.
    visit planning_setup_path
    assert_text I18n.t("planning.setups.steps.people.title")
    assert_equal "80000", find("[name='setup[you][salary]']", visible: :all).value
    click_button "Skip setup"
    assert_text I18n.t("planning.setups.skip.title")
  end

  test "a home in a state whose cities tax pay asks for the city" do
    visit planning_setup_path
    choose_birth "you", 1985
    click_button I18n.t("planning.setups.show.continue")
    click_button I18n.t("planning.setups.steps.work.working_html")
    assert_no_field "setup[place]"

    select "Texas", from: "setup[state]"
    assert_no_field "setup[place]"
    select "Ohio", from: "setup[state]"
    assert_text "Some places in Ohio tax what you earn"
    assert_no_selector "select[name='setup[place]'] option", text: "Baltimore City"
    assert_no_field "setup[local_rate_percent]"
    select I18n.t("planning.tax_home.elsewhere"), from: "setup[place]"
    assert_field "setup[local_rate_percent]"
    before = find_field("setup_tax_rate_percent")[:placeholder]
    select "Columbus", from: "setup[place]"
    assert_no_field "setup[local_rate_percent]"
    assert_no_selector "#setup_tax_rate_percent[placeholder='#{before}']"

    # The place is among the answers that outlast a reload.
    click_button I18n.t("planning.setups.show.continue")
    assert_text I18n.t("planning.setups.steps.have.title")
    visit planning_setup_path
    assert_text I18n.t("planning.setups.steps.have.title")
    click_button I18n.t("planning.setups.show.continue")
    click_button I18n.t("planning.setups.show.skip")
    click_button I18n.t("planning.setups.skip.finish")
    assert_text I18n.t("planning.setups.ready.title")
    click_button I18n.t("planning.setups.ready.open")

    assert_selector "#planning-retirement [data-planner-chart]"
    assert_equal "OH/Columbus", @user.retirement_plans.sole.tax_place

    visit planning_taxes_path
    within("#retirement-plan-taxes") { assert_text "Columbus" }
    assert_select "retirement_plan[tax_place]", selected: "Columbus"
    select "Maryland", from: "retirement_plan[tax_state]"
    select "Baltimore City", from: "retirement_plan[tax_place]"
    click_button keep
    assert_text I18n.t("retirement_plans.update.success")
    within("#retirement-plan-taxes") { assert_text "Baltimore City" }
    assert_select "retirement_plan[tax_place]", selected: "Baltimore City"
  end

  test "changes are kept only after the drawing before them is back" do
    plan_with_spending.update!(tax_by_bracket: true, tax_state: "OH")
    visit planning_taxes_path
    assert_select "retirement_plan[tax_state]", selected: "Ohio"

    # Both in one go, so the drawing is always on its way.
    execute_script(<<~JS, find_field("retirement_plan[tax_state]"), find_button(keep, visible: :all))
      const [state, keep] = arguments;
      window.submits = [];
      for (const name of ["turbo:submit-start", "turbo:submit-end"]) {
        document.addEventListener(name, ({ detail }) => {
          const kept = detail.formSubmission.submitter === keep;
          window.submits.push(`${kept ? "keep" : "draw"} ${name.split("-").pop()}`);
        });
      }
      state.value = "MD";
      state.dispatchEvent(new Event("change", { bubbles: true }));
      keep.click();
    JS

    assert_text I18n.t("retirement_plans.update.success")
    assert_equal [ "draw start", "draw end", "keep start", "keep end" ], evaluate_script("window.submits")
  end

  test "a plan is set up for a couple with a child" do
    visit planning_setup_path
    choose_birth "you", 1985
    click_button I18n.t("planning.setups.steps.people.add_partner")
    click_button I18n.t("planning.setups.show.continue")
    assert_text I18n.t("planning.setups.steps.people.title")
    fill_in "setup[partner][name]", with: "Sam"
    choose_birth "partner", 1990
    2.times { click_button I18n.t("planning.setups.steps.people.add_child") }
    fill_in "setup[children][0][name]", with: "Robin"
    choose_birth "children_0", 2018
    assert_text "Robin turns 22"
    all("button[title='#{I18n.t("planning.setups.steps.people.remove_child")}']").last.click
    click_button I18n.t("planning.setups.show.continue")

    assert_text I18n.t("planning.setups.steps.work.title.two")
    click_button "Only Sam works"
    find("label[for=setup_married].peer, label[for=setup_married]", match: :first).click
    3.times { click_button I18n.t("planning.setups.show.continue") }

    assert_no_field "setup_you_salary"
    assert_field "setup_you_social_security"
    fill_in_slider :partner_salary, "90000"
    click_button I18n.t("planning.setups.show.continue")
    click_button I18n.t("planning.setups.show.continue")
    assert_no_field "setup_you_retirement_age"
    fill_in_slider :partner_retirement_age, "60"
    assert_text "In 2050"
    click_button I18n.t("planning.setups.show.create")

    assert_text "Salary (Sam)"
    plan = @user.retirement_plans.sole
    assert_equal [ "Robin turns 22", "Sam stops working" ], plan.custom_milestones.map(&:name).sort
    assert_equal 1, plan.children.size
  end

  test "the rest of a setup can be skipped" do
    visit planning_setup_path
    choose_birth "you", 1960
    click_button I18n.t("planning.setups.show.continue")
    click_button I18n.t("planning.setups.steps.work.retired_html")
    click_button I18n.t("planning.setups.show.skip")

    assert_text I18n.t("planning.setups.skip.title")
    click_button I18n.t("planning.setups.skip.resume")
    assert_text I18n.t("planning.setups.steps.taxes.title")

    click_button I18n.t("planning.setups.show.skip")
    click_button I18n.t("planning.setups.skip.finish")
    assert_text I18n.t("planning.setups.ready.title")
    assert_not @user.retirement_plans.sole.streams.exists?(income_type: "salary")
  end

  test "a slider moves with its number, and an emptied one goes back to its estimate" do
    visit planning_setup_path
    choose_birth "you", 1985
    click_button I18n.t("planning.setups.show.continue")
    click_button I18n.t("planning.setups.steps.work.working_html")

    box = find_field("setup_tax_rate_percent")
    before = box[:placeholder]
    select "California", from: "setup[state]"
    assert_no_selector "#setup_tax_rate_percent[placeholder='#{before}']"
    estimate = box[:placeholder]
    fill_in_slider :tax_rate_percent, "90"
    assert_equal "50%", box.value
    slider = find("input[type=range][aria-label='#{I18n.t("planning.setups.fields.tax_rate_percent.label")}']")
    assert_equal "50", slider.value

    slider.send_keys(:left)
    assert_equal "49.5%", box.value

    fill_in_slider :tax_rate_percent, ""
    assert_equal [ "", estimate ], [ box.value, box[:placeholder] ]
    assert_in_delta estimate.to_f, slider.value.to_f, 0.5
  end

  test "a line opened at the bottom of the panel is scrolled into view, under its tabs" do
    plan = plan_with_spending
    8.times { |i| plan.streams.create!(kind: "expense", name: "Line #{i}", amount: "100", amount_period: "month") }
    page.current_window.resize_to(1400, 800)
    visit retirement_plan_path(tab: "spending")

    line = find("[data-stream-id='#{plan.streams.find_by!(name: "Line 7").id}']")
    line.find("summary").click
    assert_selector "[data-stream-id][open] input[type=range]"

    # It scrolls after it opens, so both are read at one moment until they hold.
    page.document.synchronize do
      in_view, tabs_on_top = line.evaluate_script(<<~JS)
        (() => {
          const scroller = this.closest("[data-plan-inputs-target=scroller]");
          const panel = scroller.getBoundingClientRect();
          const slider = this.querySelector("input[type=range]").getBoundingClientRect();
          const tabs = scroller.querySelector("[role=tablist]").getBoundingClientRect();
          return [slider.height > 0 && slider.bottom <= Math.min(panel.bottom, innerHeight), Math.abs(tabs.top - panel.top) < 1];
        })()
      JS
      raise Capybara::ExpectationNotMet, "slider in view: #{in_view}, tabs on top: #{tabs_on_top}" unless in_view && tabs_on_top
    end
  end

  private
    def choose_birth(person, year)
      find("#setup_#{person}_birth_chosen").click unless has_selector?("[data-moment-menu-target=yearInput]", wait: 0)
      pick_month year: year, month: "January"
    end

    def keep
      I18n.t("retirement_plans.inputs.keep")
    end

    def add_contribution_to(account)
      click_button I18n.t("retirement_plans.streams.form.contribution.add")
      find("[data-contribution-accounts] button", text: account).click
    end

    def plan_with_spending
      RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), streams_seeded_on: Date.current).tap do |plan|
        plan.streams.create!(kind: "expense", name: "Living costs", annual_amount: 30_000)
      end
    end

    # The words are the server's, so this waits for the plan to be drawn.
    def assert_retires_at(age)
      assert_selector "[role=slider][data-chart-marker][aria-valuenow='#{age}'][aria-valuetext='#{1985 + age}, at #{age}']"
    end

    def fill_in_number(id, number)
      box = find_field(id)
      box.send_keys([ :meta, "a" ], [ :control, "a" ], :backspace)
      box.set(number)
      box.send_keys(:tab)
    end

    def assert_total(amount)
      assert_selector "[data-estimate-of='spending_total']", text: "#{Money.new(amount, "USD").format(precision: 0)}/mo"
    end

    def fill_in_slider(name, number)
      box = find_field("setup_#{name}")
      box.send_keys([ :meta, "a" ], [ :control, "a" ], :backspace)
      box.set(number) if number.present?
      box.send_keys(:tab)
    end
end
