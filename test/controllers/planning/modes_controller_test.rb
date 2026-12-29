require "test_helper"

class Planning::ModesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    ensure_tailwind_build
  end

  test "switching to planning opens the overview with planning's navigation" do
    patch planning_mode_url(mode: "planning")
    assert_redirected_to planning_root_path
    assert @user.reload.planning_mode?

    follow_redirect!
    assert_select "nav a[href='#{planning_accounts_path}']"
    assert_select "nav a[href='#{transactions_path}']", count: 0
    assert_select "[role=group] a[aria-current=true][href='#{planning_mode_path(mode: "planning")}']"
  end

  test "planning has its own menu in place of the account list" do
    get planning_root_url
    assert_select "nav.w-60 a[aria-current=page][href='#{planning_root_path}']"
    assert_select "[data-app-layout-target=leftSidebar]", count: 0

    patch planning_mode_url(mode: "everyday")
    follow_redirect!
    assert_select "nav.w-60", count: 0
    assert_select "[data-app-layout-target=leftSidebar]"
  end

  test "the mode stays on when an account is opened" do
    @user.update_planning_mode(true)

    get account_url(accounts(:depository))

    assert_response :success
    assert_select "nav a[href='#{planning_accounts_path}']"
  end

  test "switching to everyday goes home with the everyday navigation" do
    @user.update_planning_mode(true)

    patch planning_mode_url(mode: "everyday")
    assert_redirected_to root_path
    assert_not @user.reload.planning_mode?

    follow_redirect!
    assert_select "nav a[href='#{transactions_path}']"
    assert_select "nav a[href='#{planning_accounts_path}']", count: 0
  end

  test "the switch works as a plain link, before the page's scripts have loaded" do
    get planning_mode_url(mode: "planning")
    assert_redirected_to planning_root_path
    assert @user.reload.planning_mode?

    get planning_mode_url(mode: "everyday"), headers: { "X-Sec-Purpose" => "prefetch" }
    assert @user.reload.planning_mode?

    get planning_mode_url(mode: "everyday")
    assert_redirected_to root_path
    assert_not @user.reload.planning_mode?
  end

  test "opening a planning page remembers the mode, hovering its link does not" do
    get planning_root_url, headers: { "X-Sec-Purpose" => "prefetch" }
    assert_not @user.reload.planning_mode?

    get planning_root_url
    assert @user.reload.planning_mode?
  end

  test "without preview features there is no switch, and a remembered mode is ignored" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false, "planning_mode" => true))

    get root_url
    assert_select "a[href^='#{planning_mode_path}']", count: 0
    assert_select "nav a[href='#{transactions_path}']"

    [ planning_root_url, planning_accounts_url ].each do |url|
      get url
      assert_redirected_to root_path
    end

    patch planning_mode_url(mode: "everyday")
    assert_redirected_to root_path
    assert @user.reload.planning_mode?
  end
end
