require "application_system_test_case"

# An item of the plan opened beside its chart: changed, drawn again, undone and
# kept.
class PlanPanelTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true), show_ai_sidebar: false)
    RetirementPlan.where(user: @user).delete_all
    @year = Date.current.year
    @plan = RetirementPlan.create!(user: @user, birth_year: @year - 41, end_age: 90, retirement_date: Date.new(@year + 19, 1, 1), streams_seeded_on: Date.current, own_income: true)
    @living = @plan.streams.create!(kind: "expense", name: "Everyday living", amount: "3000", amount_period: "month")
    @travel = @plan.streams.create!(kind: "expense", name: "Travel", amount: "5000", amount_period: "year")
    sign_in @user
  end

  test "an expense is changed beside its chart, undone and kept" do
    open_travel
    assert_no_button I18n.t("retirement_plans.inputs.keep")

    fill_in "retirement_plan_stream[amount]", with: "9000"
    assert_selector "#plan-section-outlook", text: "Was $41K"
    assert_selector "[data-chart-compared]", visible: :all

    click_button I18n.t("retirement_plans.inputs.undo"), exact: true
    assert_field "retirement_plan_stream[amount]", with: "5,000"
    assert_no_selector "[data-chart-compared]", visible: :all
    assert_no_button I18n.t("retirement_plans.inputs.keep")

    fill_in "retirement_plan_stream[amount]", with: "8000"
    open_step "change"
    fill_in "retirement_plan_stream[growth_rate_percent]", with: "2"
    assert_selector "[data-step-text=change]", text: "Inflation + 2%"
    click_button I18n.t("retirement_plans.inputs.keep")

    assert_current_path planning_expenses_path
    assert_selector "[data-section-item='#{@travel.id}']", text: "$8,000"
    assert_equal [ 8_000, BigDecimal("0.02") ], [ @travel.reload.annual_amount, @travel.growth_rate ]
  end

  test "marketplace insurance starts at an estimated price, which an amount typed first keeps" do
    visit new_retirement_plan_stream_path(plan_id: @plan.id, preset: "travel")
    choose_preset "marketplace"
    assert_field "retirement_plan_stream[amount]", with: /\A[\d,]{3,}\z/
    assert_text(/estimate for one person/)

    choose_preset "travel"
    assert_field "retirement_plan_stream[amount]", with: ""
    assert_no_text(/estimate for one person/)

    fill_in "retirement_plan_stream[amount]", with: "900"
    choose_preset "marketplace"
    assert_equal "900", find_field("retirement_plan_stream[amount]").value
  end

  test "arrows change an amount by a step that suits its size" do
    open_travel
    amount = find_field("retirement_plan_stream[amount]")
    amount.send_keys(:arrow_up, :arrow_up)
    assert_field "retirement_plan_stream[amount]", with: "5,200"
    fill_in "retirement_plan_stream[amount]", with: "12500"
    amount.send_keys(:arrow_up)
    assert_field "retirement_plan_stream[amount]", with: "13,000"
    # Pressed, the digits are grouped, and what is kept is the number.
    find("[data-controller~=number-step]", match: :first).find("[data-action='number-step#down']", visible: :all).click
    assert_field "retirement_plan_stream[amount]", with: "12,000"
    click_button I18n.t("retirement_plans.inputs.keep")

    assert_current_path planning_expenses_path
    assert_equal 12_000, @travel.reload.annual_amount
  end

  test "the timeline ties an end to retirement, and its arrows move it by years" do
    open_travel
    assert_selector handle(:start) + "[aria-valuenow='#{@year}']"

    drag handle(:start), to: @year + 19
    assert_chosen :start, I18n.t("planning.milestones.retirement")
    drag handle(:end), to: @year + 34
    assert_chosen :end, (@year + 33).to_s
    assert_selector "[data-chart-compared]", visible: :all

    find(handle(:start)).send_keys(:arrow_right, :arrow_right)
    assert_chosen :start, I18n.t("planning.milestones.offset.after", count: 2, name: I18n.t("planning.milestones.retirement"))
    assert_selector handle(:start) + "[aria-valuenow='#{@year + 21}']"
    click_button I18n.t("retirement_plans.inputs.keep")

    assert_current_path planning_expenses_path
    assert_equal [ [ "retirement", "from", 2 ], @year + 33 ], [ @travel.reload.start_link, @travel.end_year ]
  end

  test "a line starts and ends in a month, which the timeline follows" do
    open_travel
    open_menu :start
    assert_no_field "retirement_plan_stream[start_month]"
    fill_in "retirement_plan_stream[start_year]", with: @year + 2
    select "September", from: "retirement_plan_stream[start_month]"
    close_menu :start
    open_menu :end
    fill_in "retirement_plan_stream[end_year]", with: @year + 2
    select "November", from: "retirement_plan_stream[end_month]"
    close_menu :end
    assert_chosen :start, "Sep #{@year + 2}"
    assert_chosen :end, "Nov #{@year + 2}"

    # An arrow moves it by a year and leaves the month, and stops at the start.
    find(handle(:end)).send_keys(:arrow_left)
    assert_chosen :end, "Nov #{@year + 2}"
    find(handle(:end)).send_keys(:arrow_right)
    assert_chosen :end, "Nov #{@year + 3}"

    # A drag goes by whole years, and a year taken away takes its month along.
    drag handle(:end), to: @year + 10
    assert_chosen :end, (@year + 9).to_s
    open_menu :end
    fill_in "retirement_plan_stream[end_year]", with: ""
    assert_no_field "retirement_plan_stream[end_month]"
    close_menu :end
    click_button I18n.t("retirement_plans.inputs.keep")

    assert_current_path planning_expenses_path
    assert_equal [ @year + 2, 9, nil, nil ], [ @travel.reload.start_year, @travel.start_month, @travel.end_year, @travel.end_month ]
  end

  test "a line follows a milestone, one added on the way, or an age" do
    college = @plan.custom_milestones.new(name: "College")
    college.criteria.build(subject: "year", operator: "in", year: @year + 9, month: 9)
    college.save!
    open_travel

    open_menu :start
    find("[data-plan-timeline-target=option][data-side=start]", text: "College").click
    assert_no_field "retirement_plan_stream[start_year]"
    assert_chosen :start, "College"
    assert_selector "[data-plan-timeline-target=when][data-side=start]", text: "Sep #{@year + 9}"

    open_menu :end
    find("[data-new-milestone=end] summary").click
    find("[data-new-milestone=end] [data-new=name]").set("Move abroad")
    find("[data-new-milestone=end] [data-new=year]").set(@year + 25)
    find("[data-new-milestone=end] button").click
    assert_chosen :end, "Move abroad"
    assert_selector "[data-plan-timeline-target=line] [title='Move abroad, #{@year + 25}']"

    # Its choices can be undone like any other.
    click_button I18n.t("retirement_plans.inputs.undo"), exact: true
    assert_chosen :end, I18n.t("retirement_plans.streams.form.end_year_placeholder")
    open_menu :end
    fill_in I18n.t("planning.panel.age"), with: "80\t"
    assert_chosen :end, (@year - 41 + 80).to_s
    close_menu :end
    click_button I18n.t("retirement_plans.inputs.keep")

    assert_current_path planning_expenses_path
    assert_equal [ college.id, @year + 39 ], [ @travel.reload.start_milestone_id, @travel.end_year ]
    assert @plan.custom_milestones.exists?(name: "Move abroad")
  end

  test "part-time years start and end with milestones" do
    pay = @plan.streams.create!(kind: "income", income_type: "salary", name: "Pay", amount: "90000", amount_period: "year", end_anchor: "retirement")
    baby = @plan.custom_milestones.new(name: "Baby")
    baby.criteria.build(subject: "year", operator: "in", year: @year + 5)
    baby.save!

    visit edit_retirement_plan_stream_path(pay)
    find("[data-step=part_time] summary").click
    fill_in "retirement_plan_stream[part_time_share_percent]", with: "50"
    assert_field "retirement_plan_stream[part_time_from]"
    select "Baby", from: "retirement_plan_stream[part_time_from_anchor]"
    assert_no_field "retirement_plan_stream[part_time_from]"
    select I18n.t("planning.milestones.retirement"), from: "retirement_plan_stream[part_time_to_anchor]"
    assert_selector "[data-step-text=part_time]", text: "50% pay Baby to Retirement"
    assert_selector "[data-chart-compared]", visible: :all
    click_button I18n.t("retirement_plans.inputs.keep")

    assert_current_path planning_income_path
    assert_equal [ baby.id, true ], pay.reload.values_at(:part_time_from_milestone_id, :part_time_to_at_retirement)
  end

  test "a yearly expense becomes one paid once, or every few years" do
    open_travel
    select I18n.t("retirement_plans.streams.form.frequencies.once"), from: "retirement_plan_stream[frequency]"
    assert_text I18n.t("retirement_plans.streams.form.happens")
    assert_no_text I18n.t("retirement_plans.streams.form.ends"), exact: true
    assert_no_selector handle(:end)

    select I18n.t("retirement_plans.streams.form.frequencies.repeats"), from: "retirement_plan_stream[frequency]"
    fill_in "retirement_plan_stream[every_years]", with: "4"
    click_button I18n.t("retirement_plans.inputs.keep")

    assert_current_path planning_expenses_path
    assert_equal [ "one_off", 4, 5_000 ], [ @travel.reload.kind, @travel.every_years, @travel.annual_amount ]
  end

  test "a refused change stays open with what was entered" do
    open_travel
    fill_in "retirement_plan_stream[amount]", with: "0"
    click_button I18n.t("retirement_plans.inputs.keep")

    assert_field "retirement_plan_stream[amount]", with: "0"
    assert_selector "#plan-line-form", text: "greater than 0"
    assert_button I18n.t("retirement_plans.inputs.keep")
    assert_equal 5_000, @travel.reload.annual_amount
  end

  test "work income asks for its contributions, and a pension does not" do
    visit planning_income_path
    find("[data-section-add]").click
    find("[data-preset=salary]").click
    assert_field "retirement_plan_stream[name]", with: "Salary"
    assert_chosen :end, I18n.t("planning.milestones.retirement")
    assert_selector "[data-plan-panel-target=step][data-step=contributions]"

    # Another type brings its own name and dates with it.
    select "Pension", from: "retirement_plan_stream[preset]"
    assert_no_selector "[data-plan-panel-target=step][data-step=contributions]"
    assert_field "retirement_plan_stream[name]", with: "Pension"
    fill_in "retirement_plan_stream[amount]", with: "12000"
    assert_selector "#plan-dialog-outlook", text: I18n.t("planning.sections.income.whole_plan")
    click_button I18n.t("planning.panel.add")

    assert_selector "#plan-income [data-section-item]", text: "Pension"
    assert_equal "retirement", @plan.streams.find_by!(name: "Pension").start_anchor
  end

  test "on a phone the opened item is in view below its chart" do
    page.current_window.resize_to(390, 844)
    open_travel

    assert_in_view "#plan-line-form"

    visit planning_assets_path
    click_link accounts(:property).name
    assert_button I18n.t("planning.panel.add")
    assert_in_view "#plan-home-form"
  end

  test "an account's growth and access are drawn beside it, undone and kept" do
    # Little enough spent for savings to last past the first year end, whatever day it is today.
    @travel.destroy!
    @living.update!(amount: "10")
    account = accounts(:depository)
    visit planning_accounts_path
    find("[data-planning-account='#{account.id}'] a[href*='account_settings']").click
    assert_selector "#plan-accounts-chart"

    fill_in "retirement_plan_account_setting[growth_rate_percent]", with: "9"
    assert_selector "[data-chart-compared]", visible: :all
    open_step "access"
    assert_no_field "retirement_plan_account_setting[access_age]"
    select I18n.t("planning.account_settings.edit.accesses.locked"), from: "retirement_plan_account_setting[access]"
    fill_in "retirement_plan_account_setting[access_age]", with: "55"
    assert_selector "[data-step-text=access]", text: "Locked until 55"

    click_button I18n.t("retirement_plans.inputs.undo_all")
    assert_field "retirement_plan_account_setting[growth_rate_percent]", with: ""
    assert_no_selector "[data-chart-compared]", visible: :all
    assert_selector "[data-step-text=access]", text: I18n.t("planning.account_settings.edit.accesses.open")

    fill_in "retirement_plan_account_setting[growth_rate_percent]", with: "3"
    click_button I18n.t("retirement_plans.inputs.keep")
    assert_current_path planning_accounts_path
    assert_equal BigDecimal("0.03"), @plan.account_setting_for(account).growth_rate
  end

  test "a home's cost goes back to the unit it was in when undone" do
    home = accounts(:property)
    @plan.streams.create!(kind: "expense", source: "seeded_home", name: "Upkeep", home_cost: "upkeep", home_rate: "0.01", annual_amount: 5_500, account: home)
    visit planning_assets_path
    click_link home.name
    assert_no_button I18n.t("retirement_plans.inputs.keep")

    open_step "costs"
    within("[data-home-cost=upkeep]") { find("[data-unit=money]").click }
    assert_button I18n.t("retirement_plans.inputs.keep")
    click_button I18n.t("retirement_plans.inputs.undo"), exact: true

    within("[data-home-cost=upkeep]") do
      assert_field "retirement_plan_home[upkeep]", with: "1"
      assert_selector "[data-unit=percent][aria-pressed=true]"
    end
    assert_no_button I18n.t("retirement_plans.inputs.keep")
  end

  private
    def choose_preset(key)
      select I18n.t("retirement_plans.presets.#{key}.name"), from: "retirement_plan_stream[preset]"
    end

    def open_travel
      visit planning_expenses_path
      click_link "Travel"
      assert_selector "#plan-line-form"
    end

    def assert_in_view(selector)
      assert_operator page.evaluate_script("document.querySelector('#{selector}').getBoundingClientRect().top"), :<, 422
    end

    def open_step(key)
      step = find("[data-plan-panel-target=step][data-step=#{key}]")
      step.find("summary", match: :first).click unless step.matches_css?("[open]", wait: 0)
    end

    def open_menu(side)
      find("#retirement_plan_stream_#{side}_chosen").click
    end

    def close_menu(side)
      find("#retirement_plan_stream_#{side}_chosen").send_keys(:escape)
    end

    def assert_chosen(side, text)
      assert_selector "[data-plan-timeline-target=chosen][data-side=#{side}]", exact_text: text
    end

    def handle(side)
      "[data-plan-timeline-target=handle][data-side=#{side}]"
    end

    # By pointer, to a year's place along the line.
    def drag(selector, to:)
      line = find("[data-plan-timeline-target=line]")
      years = 91 - 41
      from = find(selector).native
      box = page.evaluate_script("(() => { const l = document.querySelector('[data-plan-timeline-target=line]').getBoundingClientRect(); const h = document.querySelector(\"#{selector.tr('"', "'")}\").getBoundingClientRect(); return [l.left, l.width, h.left + h.width / 2] })()")
      target = box[0] + box[1] * (to - @year) / years.to_f
      line.scroll_to(:center)
      page.driver.browser.action.click_and_hold(from).move_by((target - box[2]).round, 0).release.perform
    end
end
