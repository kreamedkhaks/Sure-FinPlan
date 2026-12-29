require "test_helper"

class RetirementPlan::AccountRolesTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user)
  end

  test "funding shares add up to the accounts that fund the plan" do
    funding = roles.groups.flat_map(&:rows).select { |row| row.role == :funds }.sum { |row| row.account.converted_balance }

    assert_equal funding, roles.funding_shares.sum { |share| share.money.amount }
    assert_in_delta 100, roles.funding_shares.sum(&:weight), 0.01
  end

  test "an account switched off leaves the funding shares" do
    @plan.funding_links.create!(account: accounts(:depository))

    assert_equal [ accounts(:depository).balance ], roles.funding_shares.map { |share| share.money.amount }
  end

  test "what is owed is negative" do
    card = accounts(:credit_card)
    share = roles.net_worth_shares.find { |s| s.name == card.accountable_class.display_name }

    assert_predicate share.money, :negative?
    assert_equal 0, share.weight
  end

  test "a loan with repayments in the plan is a repayment share" do
    assert_empty roles.repayment_shares

    @plan.streams.create!(kind: "expense", source: "seeded_loan", name: "Loan", annual_amount: 1200, account: accounts(:loan), end_year: Date.current.year + 9)

    assert_equal [ -accounts(:loan).balance ], roles.repayment_shares.map { |share| share.money.amount }
  end

  private
    def roles
      RetirementPlan::AccountRoles.new(@plan.reload, balance_sheet: BalanceSheet.new(@user.family, user: @user), as_of: Date.current)
    end
end
