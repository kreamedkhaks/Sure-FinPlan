require "test_helper"

class Planning::AccountsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: @user).delete_all
    sign_in @user
    ensure_tailwind_build
  end

  test "lists every counted account with its part in the plan and a link to it" do
    accounts(:vehicle).update!(exclude_from_reports: true)

    get planning_accounts_url

    assert_response :success
    assert_role accounts(:depository), "funds"
    assert_role accounts(:investment), "funds"
    assert_role accounts(:property), "net_worth"
    assert_role accounts(:credit_card), "net_worth"
    assert_select "[data-planning-account='#{accounts(:vehicle).id}']", count: 0
    assert_select "[data-planning-account] a[href='#{account_path(accounts(:property))}']"
    assert_select "[data-planning-account='#{accounts(:property).id}'] input[type=checkbox]", count: 0
  end

  test "says how each account outside the plan's savings is projected" do
    get planning_accounts_url

    assert_role_text accounts(:property), I18n.t("planning.accounts.roles.property")
    assert_role_text accounts(:vehicle), I18n.t("planning.accounts.roles.vehicle", rate: "15%")
    assert_role_text accounts(:credit_card), I18n.t("planning.accounts.roles.steady")
    assert_role_text accounts(:loan), I18n.t("planning.accounts.roles.unpaid_loan")
  end

  test "a loan shows the year its repayments end" do
    plan = RetirementPlan.create!(user: @user)
    year = Date.current.year + 9
    plan.streams.create!(kind: "expense", source: "seeded_loan", name: "Loan", annual_amount: 1200, account: accounts(:loan), end_year: year)

    get planning_accounts_url

    assert_select "[data-planning-account='#{accounts(:loan).id}'][data-role='repayments']", text: /#{year}/
  end

  test "switching an account off leaves the others funding the plan" do
    assert_difference "RetirementPlan.count", 1 do
      patch planning_account_url(accounts(:crypto)), params: { funds: "0" }
    end
    assert_redirected_to planning_accounts_path

    follow_redirect!
    assert_role accounts(:crypto), "switched_off"
    assert_role accounts(:depository), "funds"
  end

  test "the last funding account stays on, and the page says why" do
    plan = RetirementPlan.create!(user: @user)
    plan.funding_links.create!(account: accounts(:depository))

    patch planning_account_url(accounts(:depository)), params: { funds: "0" }

    assert_equal I18n.t("planning.accounts.update.last_account"), flash[:alert]
    assert_equal [ accounts(:depository).id ], plan.funding_account_ids
  end

  test "an account the plan cannot draw on is not found" do
    elsewhere = families(:empty).accounts.create!(name: "Elsewhere", currency: "USD", balance: 1, accountable: Depository.new)

    [ accounts(:property), elsewhere ].each do |account|
      patch planning_account_url(account), params: { funds: "0" }
      assert_response :not_found
    end
    assert_not RetirementPlan.exists?(user: @user)
  end

  private
    def assert_role_text(account, text)
      assert_select "#planning-account-#{account.id}-role", text: text
    end

    def assert_role(account, role)
      assert_select "[data-planning-account='#{account.id}'][data-role='#{role}']"
    end
end
