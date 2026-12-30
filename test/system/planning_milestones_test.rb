require "application_system_test_case"

# A milestone from its form to a line of spending that starts with it.
class PlanningMilestonesTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true), show_ai_sidebar: false)
    RetirementPlan.where(user: @user).delete_all
    # Forty this year, so 45 comes in five years whenever this runs.
    @year = Date.current.year
    @plan = RetirementPlan.create!(user: @user, birth_year: @year - 40, retirement_date: Date.new(@year + 20, 1, 1), streams_seeded_on: Date.current)
    @plan.streams.create!(kind: "expense", name: "Living costs", annual_amount: 30_000)
    sign_in @user
  end

  test "a user adds a milestone with two conditions, and starts spending with it" do
    visit planning_milestones_path
    click_button I18n.t("planning.milestones.list.add")
    click_on I18n.t("retirement_plans.milestones.presets.home")

    within("#plan-milestone-form") do
      fill_in "milestone[criteria_attributes][0][year]", with: @year + 10
      assert_no_button I18n.t("planning.milestones.form.remove_condition")
      click_button I18n.t("planning.milestones.form.add_condition")
      within(all("[data-milestone-form-target='criterion']", count: 2).last) do
        select I18n.t("planning.milestones.form.joiners.or"), from: find("select[name$='[joiner]']")[:id]
        select I18n.t("planning.milestones.form.subjects.age"), from: find("select[name$='[subject]']")[:id]
        find("input[name$='[age]']").set("45")
      end
      click_button I18n.t("planning.panel.add")
    end

    assert_selector "[data-milestone-row]", text: "#{@year + 5}, at 45"
    house = @plan.custom_milestones.sole
    assert_equal [ [ "year", "and" ], [ "age", "or" ] ], house.criteria.map { |criterion| [ criterion.subject, criterion.joiner ] }

    visit retirement_plan_path(tab: "spending")
    click_link I18n.t("retirement_plans.show.add_spending"), match: :first
    within("#plan-line-form") do
      fill_in "retirement_plan_stream[name]", with: "Upkeep"
      fill_in "retirement_plan_stream[amount]", with: "5000"
      find("[data-plan-panel-target=row][data-step=time]").click
      assert_field "retirement_plan_stream[start_year]"
      select house.name, from: "retirement_plan_stream[start_anchor]"
      assert_no_field "retirement_plan_stream[start_year]"
      click_button I18n.t("planning.panel.add")
    end

    assert_selector "#plan-spending [data-section-item]", text: house.name
    assert_equal [ house.id, "from", 0 ], @plan.streams.find_by!(name: "Upkeep").start_link
  end

  test "a change shows when the milestone would come, and undoing takes added conditions out" do
    house = @plan.custom_milestones.new(name: "House")
    house.criteria.build(subject: "year", operator: "in", year: @year + 10)
    house.save!
    @plan.streams.create!(kind: "expense", name: "Upkeep", annual_amount: 5_000, start_anchor: house.id)
    visit planning_milestones_path
    click_link "House"

    fill_in "milestone[criteria_attributes][0][year]", with: @year + 5
    assert_selector "#plan-section-outlook", text: "Was January #{@year + 10}, at 50"
    assert_selector "#plan-section-outlook", text: "#{@year + 5}, at 45"

    click_button I18n.t("planning.milestones.form.add_condition")
    assert_selector "[data-milestone-form-target='criterion']", count: 2
    click_button I18n.t("retirement_plans.inputs.undo"), exact: true
    assert_selector "[data-milestone-form-target='criterion']", count: 1
    assert_field "milestone[criteria_attributes][0][year]", with: (@year + 5).to_s
    click_button I18n.t("retirement_plans.inputs.undo"), exact: true
    assert_field "milestone[criteria_attributes][0][year]", with: (@year + 10).to_s
    assert_no_button I18n.t("retirement_plans.inputs.keep")

    fill_in "milestone[criteria_attributes][0][year]", with: @year + 7
    click_button I18n.t("retirement_plans.inputs.keep")
    assert_selector "[data-milestone-row='#{house.id}']", text: "#{@year + 7}, at 47"
    assert_equal @year + 7, house.criteria.reload.sole.year
  end
end
