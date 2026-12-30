require "application_system_test_case"

# Changing which money a plan spends first, in a browser.
class PlanningWithdrawalOrderTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true), show_ai_sidebar: false)
    RetirementPlan.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1960, end_age: 90, retirement_date: Date.new(2020, 1, 1), streams_seeded_on: Date.current)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 1_000, source: "manual")
    hold accounts(:depository) => 5_000, accounts(:investment) => 100_000
    sign_in @user
  end

  test "a user moves a type of money with the keyboard, sees the years change, and goes back" do
    visit planning_accounts_path
    cash_first = years_of("cash")
    taxable_first = years_of("taxable")

    handle = find("[data-sortable-list-id='taxable'] button")
    handle.send_keys(:enter)
    2.times { handle.send_keys(:up) }
    handle.send_keys(:enter)

    assert_button I18n.t("retirement_plans.withdrawal_order.reset")
    assert_equal "taxable", first_type
    assert_equal :taxable, @plan.reload.withdrawal_sources.first
    assert_text_of "cash", I18n.t("retirement_plans.withdrawal_order.unused")

    click_button I18n.t("retirement_plans.withdrawal_order.reset")
    assert_text_of "cash", cash_first
    assert_text_of "taxable", taxable_first
    assert_equal "cash", first_type
  end

  private
    def hold(amounts)
      amounts.each do |account, amount|
        account.balances.delete_all
        account.balances.create!(date: Date.current, currency: account.currency, balance: amount, start_cash_balance: amount, start_non_cash_balance: 0,
                                 cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
      end
    end

    def row(source)
      "[data-sortable-list-id='#{source}'] [data-withdrawal-years]"
    end

    def years_of(source) = find(row(source)).text
    def assert_text_of(source, text) = assert_selector(row(source), text: text)
    def first_type = find("#withdrawal-order [data-sortable-list-target='item']:first-child")["data-sortable-list-id"]
end
