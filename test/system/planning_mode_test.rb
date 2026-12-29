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

  test "on a phone one button switches modes" do
    page.current_window.resize_to(390, 844)
    visit root_path

    click_link I18n.t("layouts.application.mode_switch.to_planning")
    assert_current_path planning_root_path

    click_link I18n.t("layouts.application.mode_switch.to_everyday")
    assert_current_path root_path
  end
end
