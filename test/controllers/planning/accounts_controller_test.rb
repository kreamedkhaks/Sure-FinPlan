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

    assert_role_text accounts(:property), net_worth_text("property")
    assert_role_text accounts(:vehicle), net_worth_text("vehicle", rate: "15%")
    assert_role_text accounts(:credit_card), net_worth_text("steady")
    assert_role_text accounts(:loan), net_worth_text("unpaid_loan")
  end

  test "a loan shows the year its repayments end" do
    plan = RetirementPlan.create!(user: @user)
    year = Date.current.year + 9
    plan.streams.create!(kind: "expense", source: "seeded_loan", name: "Loan", annual_amount: 1200, account: accounts(:loan), end_year: year)

    get planning_accounts_url

    assert_select "[data-planning-account='#{accounts(:loan).id}'][data-role='repayments']", text: /#{year}/
  end

  test "a plan with a retirement to run to shows each account over time" do
    get planning_accounts_url
    assert_select "#account-balances", count: 0

    plan = RetirementPlan.create!(user: @user, birth_year: Date.current.year - 40, retirement_date: 20.years.from_now)
    plan.streams.create!(kind: "expense", source: "manual", name: "Living", annual_amount: 1200)
    plan.account_setting_for(accounts(:depository)).update!(growth_rate: "0.01")
    get planning_accounts_url

    funding = plan.eligible_funding_accounts.pluck(:name)
    legend = css_select("#account-balances-chart [data-chart-legend] li").map { |item| item.text.strip }
    assert_includes legend, accounts(:depository).name
    assert_empty legend - funding
    assert_select "#account-balances-table tbody tr", count: plan.end_age - 40 + 1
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
    def net_worth_text(key, **values)
      I18n.t("planning.accounts.roles.net_worth", terms: I18n.t("planning.accounts.net_worth_terms.#{key}", **values).downcase_first)
    end

    def assert_role_text(account, text)
      assert_select "#planning-account-#{account.id}-role", text: text
    end

    def assert_role(account, role)
      assert_select "[data-planning-account='#{account.id}'][data-role='#{role}']"
    end
end
