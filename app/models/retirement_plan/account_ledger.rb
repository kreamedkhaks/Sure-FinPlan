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
  # `converted` is what moved from each account to a Roth as the year ended,
  # `harvested` the gain taken in each as it did, and `shielded` what pre-tax
  # accounts were spared. `allowance` is what the pool was held to for that, nil
  # without one, and `taxed_income` what the bill is on, nil without one.
  # `over_limit` says that pre-tax money came out although income was past what
  # the strategy holds withdrawals to.
  Record = Data.define(:year, :opening, :paid_in, :contribution, :workplace, :withdrawal, :accounts, :sources, :bill, :converted, :harvested, :shielded, :allowance, :taxed_income, :over_limit)

  # What came out of an account: `amount` with the `penalty` in it, of which
  # `income` and `gain` were taxed as such. Both are nil without tax.
  Source = Data.define(:account_id, :amount, :income, :gain, :penalty)

  # A conversion can come out without a penalty from the fifth year after it.
  CONVERSION_YEARS = 5
  # Dollars a year can be over a limit by from rounding alone.
  ROUNDING = 2.0
  # A year as it goes with some months: the RetirementPlan::AccountPool::Year,
  # what it is taxed on, what is converted and harvested as it ends, what was
  # shielded, and the allowance.
  Outcome = Data.define(:passed, :taxed, :converted, :harvested, :shielded, :allowance) do
    def initialize(passed:, taxed: nil, converted: {}, harvested: {}, shielded: 0, allowance: nil)
      super
    end
  end

  # `untaxed_by_year` is #untaxed as each year ended, for a plan that works tax out.
  attr_reader :records, :untaxed_by_year

  # @param accounts [RetirementPlan::Simulation::Accounts]
  # @param taxes [RetirementPlan::Taxes, nil] what its strategy goes by
  # @param health [RetirementPlan::HealthCosts, nil] the same
  def initialize(accounts, taxes: nil, health: nil)
    @strategy = accounts.strategy if taxes
    @taxes = taxes
    @health = health
    @conversions = []
    @pool = accounts.pool
    @balances = accounts.balances
    @paid_in = accounts.paid_in
    @savings = @pool.pots.to_h { |pot| [ pot.id, savings_in(pot) ] }
    @records = []
    @untaxed_by_year = {}
  end

  # What a RetirementPlan::TaxedFlows::Year is taxed on with these months:
  # what comes out of the accounts, with what an early withdrawal loses to its
  # penalty and what has to come out anyway, and the interest and dividends of
  # the year.
  def taxed_part(stretches, year)
    outcome(stretches, year).taxed
  end

  # Takes the accounts through a RetirementPlan::TaxedFlows::Year's months and
  # records it.
  def pass(year, stretches, bill: nil)
    opening = @balances
    outcome = bill ? outcome(stretches, year) : Outcome.new(passed: advance(stretches, year))
    passed = outcome.passed
    contribution, workplace, withdrawal = %i[contribution workplace withdrawn].map { |amount| stretches.sum(&amount) }

    @records << Record.new(year: year.year, opening: opening, paid_in: @paid_in, contribution: contribution, workplace: workplace, withdrawal: withdrawal,
                           accounts: after_converting(passed, outcome.converted), sources: sources_of(passed, taxed: bill), bill: bill, converted: outcome.converted,
                           harvested: outcome.harvested, shielded: outcome.shielded, allowance: outcome.allowance, taxed_income: (year.income.drawing(outcome.taxed) if bill),
                           over_limit: bill.present? && over_limit?(outcome, year))
    carry(passed, opening, contribution - workplace, stretches, year.share) if bill
    outcome.harvested.each { |id, gain| @savings.fetch(id).add_basis(gain) }
    convert(outcome.converted, year.year)
    @untaxed_by_year[year.year] = untaxed if bill
    @balances = @records.last.accounts.balances
    @paid_in = with_conversions_open_in(year.year + 1, passed.paid_in)
  end

  # What the accounts hold that is still to be taxed: as income, and as gains.
  def untaxed
    { income: @savings.values.sum(&:deferred), gain: @savings.values.sum(&:gain) }
  end

  private
    # A search for a strategy simulates the plan for seconds on end, so it lets
    # other requests go first, as RetirementPlan::MonteCarlo does.
    def advance(stretches, year, allowance: nil)
      Thread.pass
      @pool.advance(@balances, year: year.year, stretches: stretches, paid_in: @paid_in, allowance: allowance)
    end

    # Nil in a year it does nothing in. It counts in whole years: brackets are
    # for one.
    def strategy_in(year)
      @strategy if year.share == 1 && @strategy&.runs_in?(year.year, health: @health)
    end

    def outcome(stretches, year)
      key = [ year.year, stretches ]
      return @outcome.last if @outcome && @outcome.first == key

      strategy = strategy_in(year)
      passed = unshielded = advance(stretches, year)
      allowance = room(year, taxed_on(passed, year) { |pot| pot.tax != :deferred }) if strategy&.shields_in?(year.year)
      passed = advance(stretches, year, allowance: allowance) if allowance
      taxed = taxed_on(passed, year)
      converted = strategy&.converts_in?(year.year) ? conversions_in(passed, year, taxed) : {}
      converted.each { |id, amount| taxed += RetirementPlan::Taxes::Drawn.of(pot(id).owner, income: @savings.fetch(id).taxed_part_of(amount).income) }
      harvested = strategy&.harvests_in?(year.year) ? harvests_in(passed, year, taxed) : {}
      harvested.each { |id, gain| taxed += RetirementPlan::Taxes::Drawn.of(pot(id).owner, gain: gain) }

      outcome = Outcome.new(passed: passed, taxed: taxed, converted: converted, harvested: harvested, allowance: allowance,
                            shielded: allowance ? [ pretax_from(unshielded) - pretax_from(passed), 0 ].max : 0)
      @outcome = [ key, outcome ]
      outcome
    end

    def pretax_from(passed)
      passed.withdrawals.sum { |id, amount| pot(id).tax == :deferred ? amount : 0 }
    end

    # What a year is taxed on, of all its accounts or of those the block picks.
    def taxed_on(passed, year)
      passed.withdrawals.reduce(earned_in(year)) do |sum, (id, taken)|
        next sum if block_given? && !yield(pot(id))

        sum + drawn_from(id, taken, passed.early_growth.fetch(id, 0))
      end
    end

    def over_limit?(outcome, year)
      return false unless strategy_in(year)&.shields_in?(year.year)
      return false if outcome.passed.withdrawals.none? { |id, _| pot(id).tax == :deferred }

      room(year, outcome.taxed - RetirementPlan::Taxes::Drawn.new(income: ROUNDING)).zero?
    end

    # Under the strategy's target and limits, on top of the plan's income and
    # `taxed`: how much more can come out of the accounts of a kind of `tax`.
    def room(year, taxed, tax: :deferred)
      @strategy.room(year.year, year.income.drawing(taxed), taxes: @taxes, health: @health, coverage: year.coverage,
                     partner_share: partner_share(tax), as: tax == :taxable ? :gain : :income)
    end

    def partner_share(tax)
      held = @pool.pots.select { |pot| pot.tax == tax }.group_by(&:owner).transform_values { |pots| pots.sum { |pot| @balances.fetch(pot.id) }.to_f }
      held.values.sum.positive? ? (held.fetch(:partner, 0) + held.fetch(:both, 0) / 2) / held.values.sum : 0
    end

    # From each account in turn, of what the year leaves in it.
    def conversions_in(passed, year, taxed)
      left = [ room(year, taxed), @strategy.conversion_cap_in(year.year) ].compact.min
      @strategy.converted_among(@pool.convertible).each_with_object({}) do |pot, converted|
        amount = [ passed.balances.fetch(pot.id), left ].min.to_d.round(2, :down)
        next unless amount.positive?

        converted[pot.id] = amount
        left -= amount
      end
    end

    # Of the gain each account ends the year with. Selling and buying back the
    # same day leaves its balance as it was.
    def harvests_in(passed, year, taxed)
      left = [ room(year, taxed, tax: :taxable), @strategy.harvest_cap_in(year.year) ].compact.min
      @strategy.harvested_among(@pool.harvestable).each_with_object({}) do |pot, harvested|
        savings = @savings.fetch(pot.id).dup
        savings.move(withdrawn: passed.withdrawals.fetch(pot.id, 0), growth: passed.growth.fetch(pot.id) - passed.fees.fetch(pot.id))
        savings.add_basis(yearly_income_of(pot, @balances, year.share))
        gain = [ savings.gain, left ].min.floor(2)
        next unless gain.positive?

        harvested[pot.id] = gain
        left -= gain
      end
    end

    # The interest and dividends of a year, taxed as they are paid.
    def yearly_income_of(pot, opening, share)
      opening.fetch(pot.id) * (pot.interest_rate + pot.dividend_rate) * share
    end

    def after_converting(passed, converted)
      return passed if converted.empty?

      balances = passed.balances.dup
      converted.each do |id, amount|
        balances[id] -= amount
        balances[@pool.roth_for(pot(id)).id] += amount
      end
      passed.with(balances: balances)
    end

    def convert(converted, year)
      converted.each do |id, amount|
        roth = @pool.roth_for(pot(id))
        @savings.fetch(id).move(withdrawn: amount, growth: 0)
        @savings.fetch(roth.id).add_as(:free, amount)
        @conversions << [ year + CONVERSION_YEARS, roth.id, amount ]
      end
    end

    # Until then a conversion counts as the Roth's growth, so the few plans that
    # have to live on one early are charged too much for it, not too little.
    def with_conversions_open_in(year, paid_in)
      open, @conversions = @conversions.partition { |from, _, _| from <= year }
      open.each_with_object(paid_in.dup) { |(_, id, amount), all| all[id] = all.fetch(id, 0) + amount if pot(id).layered }
    end

    def sources_of(passed, taxed:)
      passed.withdrawals.map do |id, amount|
        drawn = drawn_from(id, amount, passed.early_growth.fetch(id, 0)) if taxed
        Source.new(account_id: id, amount: amount, income: drawn&.income, gain: drawn&.gain, penalty: passed.penalties.fetch(id, 0))
      end
    end

    # The growth of a layered account is income while it has a penalty.
    def drawn_from(id, amount, early_growth)
      drawn = @savings.fetch(id).taxed_part_of(amount)
      income = drawn.income
      income += (1 - income / amount.to_f) * early_growth.to_f if early_growth.positive?
      RetirementPlan::Taxes::Drawn.of(pot(id).owner, income: income, gain: drawn.gain)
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
    def carry(passed, opening, saved, stretches, share)
      @pool.pots.each do |pot|
        savings = @savings.fetch(pot.id)
        savings.move(withdrawn: passed.withdrawals.fetch(pot.id, 0), growth: passed.growth.fetch(pot.id) - passed.fees.fetch(pot.id))
        # Taxed already, so it isn't a gain when it comes out.
        savings.add_basis(yearly_income_of(pot, opening, share))
      end
      @savings.fetch(@pool.reinvested_to).add_as(:taxable, passed.reinvested)
      @savings.fetch(@pool.savings_to).add_as(pot(@pool.savings_to).tax, saved)
      # What went in before tax is taxed when it comes out, wherever it goes.
      stretches.flat_map { |stretch| stretch.deposits.to_a }.each do |deposit, amount|
        id = @pool.deposit_to(deposit)
        @savings.fetch(id).add_as(deposit.taxed ? pot(id).tax == :free ? :free : :taxable : :deferred, amount)
      end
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
