require "test_helper"

class RetirementPlan::AccountCostTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:investment)
    @account.holdings.delete_all
    @account.entries.destroy_all
    @account.update!(balance: 10_000, currency: "USD")
  end

  test "what isn't known is taken to be the assumed share" do
    assert_equal 0.5, share
    hold securities(:aapl), amount: 10_000, cost: nil
    assert_equal 0.5, share
  end

  test "each holding's cost counts, and cash is all cost" do
    hold securities(:aapl), amount: 6_000, cost: 30
    hold securities(:msft), amount: 2_000, cost: nil

    # 3,000 paid for 100 shares, half of the 2,000, and 2,000 in cash.
    assert_in_delta 0.6, share, 0.0001
  end

  test "an account worth less than was paid has more cost than balance" do
    hold securities(:aapl), amount: 10_000, cost: 200

    assert_in_delta 2, share, 0.0001
  end

  private
    def share
      RetirementPlan::AccountCost.new(@account.reload, assumed: 0.5).share
    end

    def hold(security, amount:, cost:)
      @account.holdings.create!(security: security, date: Date.current, qty: 100, price: amount / 100.0, amount: amount, currency: "USD",
                                cost_basis: cost, cost_basis_source: ("provider" if cost))
    end
end
