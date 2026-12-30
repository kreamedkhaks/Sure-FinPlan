# How much of an investment account's balance is what its holdings cost, from
# what Sure has recorded.
class RetirementPlan::AccountCost
  # `assumed` is the share taken for a holding whose cost isn't known, and for
  # an account without holdings.
  def initialize(account, assumed:)
    @account = account
    @assumed = assumed
  end

  # Above 1 for an account worth less than was paid. Cash in it is all cost.
  def share
    holdings = @account.current_holdings.to_a
    return @assumed if holdings.empty? || !@account.balance.positive?

    Holding.preload_avg_costs(holdings)
    held = holdings.map { |holding| [ holding.amount_in_account_currency(unconvertible: 0), cost_share(holding) ] }
    cash = [ @account.balance - held.sum(&:first), 0 ].max
    total = held.sum(&:first) + cash
    total.positive? ? (held.sum { |value, share| value * share } + cash) / total : @assumed
  end

  private
    def cost_share(holding)
      return @assumed unless holding.avg_cost && holding.amount.to_d.positive?

      holding.avg_cost.amount * holding.qty / holding.amount
    end
end
