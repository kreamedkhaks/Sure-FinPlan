require "test_helper"

# Switching single accounts in and out of the set that funds the plan.
class RetirementPlan::FundingTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user)
    @eligible = @plan.eligible_funding_accounts.pluck(:id)
  end

  test "taking an account out of the default set links the rest and lowers the total" do
    as_of = Date.current
    account = accounts(:depository)
    account.balances.create!(date: as_of, balance: 700, currency: account.currency)
    before = @plan.funding_money(as_of: as_of).amount

    assert @plan.update_funding(account, funds: false)

    assert_equal (@eligible - [ account.id ]).sort, @plan.funding_account_ids.sort
    assert_equal before - 700, RetirementPlan.find(@plan.id).funding_money(as_of: as_of).amount
  end

  test "putting the last one back returns to the default set, with no links" do
    @plan.update_funding(accounts(:depository), funds: false)
    @plan.update_funding(accounts(:depository), funds: true)

    assert_empty @plan.funding_links.reload
    assert_equal @eligible.sort, @plan.funding_account_ids.sort
  end

  test "taking out the only funding account is refused" do
    @plan.funding_links.create!(account: accounts(:investment))

    assert_not @plan.update_funding(accounts(:investment), funds: false)
    assert_equal [ accounts(:investment).id ], @plan.funding_account_ids
  end

  # A hidden account keeps its link, so it funds the plan again once shown.
  test "a link to an account that cannot fund the plan now is kept" do
    @plan.funding_links.create!(account: accounts(:investment))
    @plan.funding_links.create!(account: accounts(:crypto))
    accounts(:crypto).update!(exclude_from_reports: true)

    assert @plan.update_funding(accounts(:depository), funds: true)

    assert_includes @plan.funding_links.pluck(:account_id), accounts(:crypto).id
    assert_equal [ accounts(:investment).id, accounts(:depository).id ].sort, @plan.funding_account_ids.sort
  end
end
