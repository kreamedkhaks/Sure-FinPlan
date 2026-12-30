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

  test "spending can be split by category, with rent for someone without a home" do
    accounts(:property).update!(subtype: "investment_property")
    visit planning_setup_path
    select "1985", from: "setup[you][birth_year]"
    click_button I18n.t("planning.setups.show.continue")
    click_button I18n.t("planning.setups.steps.work.working_html")
    3.times { click_button I18n.t("planning.setups.show.continue") }

    fill_in_slider :rent, "1200"
    fill_in_slider :monthly_spending, "3000"
    click_button I18n.t("planning.setups.steps.spending.split")
    assert_no_selector "#setup_monthly_spending"
    assert_selector "[data-estimate-of='spending_total']", text: "$3,000/mo"
    fill_in_slider :category_food, "1000"
    assert_selector "[data-estimate-of='spending_total']", text: "$3,340/mo"

    # A figure past the end of the scale takes the numbers under it along.
    fill_in_slider :category_other, "5000"
    assert_equal "6K", find("#setup_category_other").ancestor("[data-controller]", match: :first).all("[data-value]").last.text
    fill_in_slider :category_other, "360"

    # Figures that come back while someone types leave their box alone.
    box = find("#setup_category_home")
    box.click
    box.send_keys [ (RUBY_PLATFORM.include?("darwin") ? :command : :control), "a" ], "5"
    assert_selector "[data-estimate-of='spending_total']", text: "$2,565/mo"
    assert_equal "5", box.value
    fill_in_slider :category_home, "780"

    # The split outlasts a reload too.
    visit planning_setup_path
    assert_selector "[data-estimate-of='spending_total']", text: "$3,340/mo"
    click_button I18n.t("planning.setups.show.continue")
    click_button I18n.t("planning.setups.show.create")
    assert_text I18n.t("planning.setups.ready.title")

    names = @user.retirement_plans.reload.sole.streams.where(kind: "expense", source: "manual").pluck(:name)
    assert_equal %i[rent category_food category_home category_transport category_health category_fun category_other].map { |name| RetirementPlan::Setup.line_name(name) }.sort, names.sort
  end

  test "no work card is chosen until one is, and the choice is kept" do
    chosen = "[data-plan-setup-target='workChoice'][aria-pressed='true']"
    visit planning_setup_path
    select "1985", from: "setup[you][birth_year]"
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
    select "1988", from: "setup[partner][birth_year]"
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
    select "1985", from: "setup[you][birth_year]"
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

    fill_in_slider :you_salary, "80,000"
    click_button I18n.t("planning.setups.fields.bonus.label")
    fill_in_slider :you_bonus, "5000"
    assert_selector "[data-estimate-of='you_social_security']", text: "$2,911/mo"
    click_button I18n.t("planning.setups.show.continue")

    assert_selector "[data-spending-basis]"
    assert_text I18n.t("planning.setups.figures.spending")
    fill_in_slider :monthly_spending, "3000"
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
    assert_selector "#planning-retirement [data-planner-outcome]"

    plan = @user.retirement_plans.reload.sole
    assert_equal [ "Ours", 1985, Date.new(2045, 1, 1) ], [ plan.name, plan.birth_year, plan.retirement_date ]
    assert_equal [ 80_000, 5_000, 36_000 ], [ *%w[salary bonus].map { |type| plan.streams.find_by!(income_type: type).annual_amount }, plan.streams.find_by!(source: "manual", kind: "expense").annual_amount ]

    # What was typed for this plan is gone with it, and the next one starts
    # from what was saved.
    visit planning_setup_path
    assert_text I18n.t("planning.setups.steps.people.title")
    assert_equal "80000", find("[name='setup[you][salary]']", visible: :all).value
    click_button "Skip setup"
    assert_text I18n.t("planning.setups.skip.title")
  end

  test "a plan is set up for a couple with a child" do
    visit planning_setup_path
    select "1985", from: "setup[you][birth_year]"
    click_button I18n.t("planning.setups.steps.people.add_partner")
    click_button I18n.t("planning.setups.show.continue")
    assert_text I18n.t("planning.setups.steps.people.title")
    fill_in "setup[partner][name]", with: "Sam"
    select "1990", from: "setup[partner][birth_year]"
    2.times { click_button I18n.t("planning.setups.steps.people.add_child") }
    fill_in "setup[children][0][name]", with: "Robin"
    select "2018", from: "setup[children][0][birth_year]"
    assert_text "Robin turns 22"
    all("button[title='#{I18n.t("planning.setups.steps.people.remove_child")}']").last.click
    click_button I18n.t("planning.setups.show.continue")

    assert_text I18n.t("planning.setups.steps.work.title.two")
    click_button "Only Sam works"
    find("label[for=setup_married].peer, label[for=setup_married]", match: :first).click
    click_button I18n.t("planning.setups.show.continue")
    click_button I18n.t("planning.setups.show.continue")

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
    select "1960", from: "setup[you][birth_year]"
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
    select "1985", from: "setup[you][birth_year]"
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

  private
    def fill_in_slider(name, number)
      box = find_field("setup_#{name}")
      box.send_keys([ :meta, "a" ], [ :control, "a" ], :backspace)
      box.set(number) if number.present?
      box.send_keys(:tab)
    end
end
