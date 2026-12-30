# A plan's years on the accounts that fund it, one record a year: what came out
# of each account and how it was taxed, what went in, and what was left.
#
# Every figure of an account comes from here, so the tax a year pays and the
# balances it leaves can't be worked out from two different years. A
# RetirementPlan::AccountPool says which accounts a withdrawal draws on, and a
# RetirementPlan::TaxedSavings for each what of it is income or a gain.
class RetirementPlan::AccountLedger
  # `withdrawal` is what the year needed and `contribution` what it saved, of
  # which `workplace` went into a workplace plan. `accounts` is the year as the
  # pool worked it out, `sources` what each account gave, in the order they
  # paid, and `bill` the year's RetirementPlan::Taxes::Bill, nil for a plan that
  # doesn't work tax out. `paid_in` is the opening one, as the pool takes it.
  Record = Data.define(:year, :opening, :paid_in, :contribution, :workplace, :withdrawal, :accounts, :sources, :bill)

  # What came out of an account: `amount` with the `penalty` in it, of which
  # `income` and `gain` were taxed as such. Both are nil without tax.
  Source = Data.define(:account_id, :amount, :income, :gain, :penalty)

  attr_reader :records

  # @param accounts [RetirementPlan::Simulation::Accounts]
  def initialize(accounts)
    @pool = accounts.pool
    @balances = accounts.balances
    @paid_in = accounts.paid_in
    @savings = @pool.pots.to_h { |pot| [ pot.id, savings_in(pot) ] }
    @records = []
  end

  # What a RetirementPlan::TaxedFlows::Year is taxed on when it needs an amount
  # from the accounts, with what an early withdrawal loses to its penalty, what
  # has to come out anyway, and the interest and dividends of the year.
  def taxed_part(amount, year)
    @pool.drawn(@balances, amount, year: year.year, fraction: year.share, paid_in: @paid_in).reduce(earned_in(year)) do |sum, (id, taken)|
      sum + drawn_from(id, taken, year.year)
    end
  end

  # Takes the accounts through a RetirementPlan::TaxedFlows::Year and records it.
  def pass(year, withdrawal:, contribution:, bill: nil)
    workplace = [ year.workplace, contribution ].min
    opening = @balances
    passed = @pool.advance(opening, year: year.year, withdrawal: withdrawal, savings: contribution - workplace, retirement_savings: workplace, fraction: year.share, paid_in: @paid_in)

    @records << Record.new(year: year.year, opening: opening, paid_in: @paid_in, contribution: contribution, workplace: workplace, withdrawal: withdrawal,
                           accounts: passed, sources: sources_of(passed, year.year, taxed: bill), bill: bill)
    carry(passed, opening, contribution - workplace, workplace, year.share) if bill
    @balances = passed.balances
    @paid_in = passed.paid_in
  end

  private
    def sources_of(passed, year, taxed:)
      passed.withdrawals.map do |id, amount|
        drawn = drawn_from(id, amount, year) if taxed
        Source.new(account_id: id, amount: amount, income: drawn&.income, gain: drawn&.gain, penalty: passed.penalties.fetch(id, 0))
      end
    end

    # The growth of a layered account is income while it has a penalty.
    def drawn_from(id, amount, year)
      pot = pot(id)
      drawn = @savings.fetch(id).taxed_part(amount)
      income = drawn.income
      income += (1 - income / amount.to_f) * [ amount - @paid_in.fetch(id, 0), 0 ].max.to_f if pot.layered_in?(year) && amount.positive?
      RetirementPlan::Taxes::Drawn.of(pot.owner, income: income, gain: drawn.gain)
    end

    # Interest and dividends go by what the accounts hold as the year starts, as
    # what is left once it is paid for depends on the tax on them.
    def earned_in(year)
      return @earned.last if @earned && @earned.first == year.year

      earned = @pool.pots.reduce(RetirementPlan::Taxes::Drawn.new) do |sum, pot|
        next sum if pot.interest_rate.zero? && pot.dividend_rate.zero?

        held = @balances.fetch(pot.id).to_f * year.share.to_f
        sum + RetirementPlan::Taxes::Drawn.of(pot.owner, interest: held * pot.interest_rate.to_f, gain: held * pot.dividend_rate.to_f)
      end
      @earned = [ year.year, earned ]
      earned
    end

    # Moves what is known of each account's money along with its balance.
    def carry(passed, opening, saved, workplace, share)
      @pool.pots.each do |pot|
        left = opening.fetch(pot.id) - passed.withdrawals.fetch(pot.id, 0)
        savings = @savings.fetch(pot.id)
        savings.withdraw(passed.withdrawals.fetch(pot.id, 0))
        next unless left.positive?

        savings.grow((left + passed.growth.fetch(pot.id) - passed.fees.fetch(pot.id)) / left)
        # Taxed already, so it isn't a gain when it comes out.
        savings.add_basis(left * (pot.interest_rate + pot.dividend_rate) * share)
      end
      @savings.fetch(@pool.reinvested_to).add_as(:taxable, passed.reinvested)
      @savings.fetch(@pool.savings_to).add_as(pot(@pool.savings_to).tax, saved)
      # Paid in before tax, so it is taxed when it comes out wherever it goes.
      @savings.fetch(@pool.retirement_savings_to).add_as(:deferred, workplace)
    end

    def savings_in(pot)
      held = @balances.fetch(pot.id)
      mix = case pot.tax
      when :deferred then { deferred: held }
      when :free then { free: held }
      else { taxable: held, basis: held * pot.basis_share }
      end
      RetirementPlan::TaxedSavings.new(RetirementPlan::TaxedSavings::Mix.new(**mix))
    end

    def pot(id)
      (@pots ||= @pool.pots.index_by(&:id)).fetch(id)
    end
end
