# How the money in a plan's accounts is taxed as it comes out, year by year: a
# RetirementPlan::AccountPool says which accounts a withdrawal draws on, and a
# RetirementPlan::TaxedSavings for each what of it is income or a gain.
class RetirementPlan::TaxedAccounts
  # @param accounts [RetirementPlan::Simulation::Accounts]
  def initialize(accounts)
    @pool = accounts.pool
    @balances = accounts.balances
    @savings = @pool.pots.to_h { |pot| [ pot.id, savings_in(pot) ] }
  end

  # What of an amount needed in a year is taxed as income, and what is a gain,
  # with what an early withdrawal loses to its penalty.
  def taxed_part(amount, year)
    @pool.drawn(@balances, amount, year: year).reduce([ 0.0, 0.0 ]) do |sums, (id, taken)|
      sums.zip(@savings.fetch(id).taxed_part(taken)).map(&:sum)
    end
  end

  # Takes the accounts through a RetirementPlan::TaxedFlows::Year.
  def pass(year, withdrawal:, contribution:)
    workplace = [ year.untaxed, contribution ].min
    passed = @pool.advance(@balances, year: year.year, withdrawal: withdrawal, savings: contribution - workplace, retirement_savings: workplace, fraction: year.share)

    @pool.pots.each do |pot|
      left = @balances.fetch(pot.id) - passed.withdrawals.fetch(pot.id, 0)
      savings = @savings.fetch(pot.id)
      savings.withdraw(passed.withdrawals.fetch(pot.id, 0))
      savings.grow((left + passed.growth.fetch(pot.id) - passed.fees.fetch(pot.id)) / left) if left.positive?
    end
    @savings.fetch(@pool.savings_to).add_as(tax_of(@pool.savings_to), contribution - workplace)
    # Paid in before tax, so it is taxed when it comes out wherever it goes.
    @savings.fetch(@pool.retirement_savings_to).add_as(:deferred, workplace)
    @balances = passed.balances
  end

  private
    def savings_in(pot)
      held = @balances.fetch(pot.id)
      mix = case pot.tax
      when :deferred then { deferred: held }
      when :free then { free: held }
      else { taxable: held, basis: held * pot.basis_share }
      end
      RetirementPlan::TaxedSavings.new(RetirementPlan::TaxedSavings::Mix.new(**mix))
    end

    def tax_of(id)
      @pool.pots.find { |pot| pot.id == id }.tax
    end
end
