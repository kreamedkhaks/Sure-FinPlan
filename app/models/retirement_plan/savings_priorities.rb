# Fill target balances from new savings only. Existing balances are never swept
# and remain available under the plan's usual withdrawal order.
class RetirementPlan::SavingsPriorities
  def self.eligible?(account)
    RetirementPlan::AccountSuggestion.new(account).kind.in?(%i[cash taxable])
  end

  # Both the decimal ledger and the Float replay use the same order.
  def self.allocate(amount, balances, targets, remainder)
    targets.each do |id, target|
      break unless amount.positive?

      gap = target - balances.fetch(id)
      next unless gap.positive?

      saved = [ gap, amount ].min
      yield id, saved
      amount -= saved
    end
    yield remainder, amount if amount.positive?
  end

  def initialize(plan)
    @plan = plan
  end

  def choices_for(accounts)
    accounts.select { |account| self.class.eligible?(account) }.map { |account| [ account.name, account.id ] }
  end

  def visible_targets(choices)
    ids = choices.map(&:last)
    @plan.savings_targets.select { |id, _| ids.include?(id) }
  end

  def update(account_id, rows)
    available = @plan.eligible_funding_accounts.where(id: @plan.funding_account_ids)
    account = available.find(account_id) if account_id.present?
    changes = { savings_account: account }
    if rows
      choices = choices_for(available.includes(:accountable)).map(&:last)
      targets = rows.reject { |row| row[:account_id].blank? && row[:amount].blank? }
      ids = targets.map { |row| row[:account_id] }
      return false unless ids.uniq == ids && (ids - choices).empty?
      return false if ids.any? && (!account || ids.include?(account.id))
      return false unless targets.all? { |row| valid_amount?(row[:amount]) }

      changes[:savings_targets] = targets.map { |row| [ row[:account_id], row[:amount].to_d.to_s("F") ] }
    end
    @plan.update(changes)
  end

  private
    def valid_amount?(amount)
      amount.to_s.match?(/\A\d{1,14}(?:\.\d{1,2})?\z/) && amount.to_d.positive?
    end
end
