# What a projection puts away and takes out each year once tax is paid, and the
# tax itself, with what the year's income changes about health insurance.
#
# Tax is paid in the year it is owed on. A withdrawal has to cover the tax it
# brings as well, so it is raised until it does.
class RetirementPlan::TaxedFlows
  # A year before tax: `parts`, the RetirementPlan::Stretch::Parts of the
  # `share` of the year it covers, and `income` its RetirementPlan::Taxes::Income. `untaxed` is what of
  # the pay put into workplace plans no tax was paid on, and `growth` what the
  # year grows by. `coverage` is its RetirementPlan::HealthCosts::Coverage, nil
  # without any.
  Year = Data.define(:year, :parts, :income, :share, :untaxed, :growth, :coverage) do
    def initialize(coverage: nil, **)
      super
    end

    # Its months with a tax paid over them, and `extra` with its first one-off
    # cost.
    def stretches(bill = 0, extra: 0)
      paying = parts.index { |part| part.one_offs.negative? } unless extra.zero?
      RetirementPlan::Stretch.year(parts.each_with_index.map { |part, n| n == paying ? part.with(one_offs: part.one_offs - extra) : part }, bill: bill)
    end

    def one_off_cost?
      parts.any? { |part| part.one_offs.negative? }
    end
  end

  # Withdrawals settle to the cent within a few rounds: each adds only the tax
  # on the last one's increase.
  ROUNDS = 60
  # Paying a full premium can take enough out to earn the subsidy, which then
  # takes too little out to keep it. A year that hasn't settled by this round
  # goes without.
  ROUNDS_WITH_SUBSIDY = 30

  # `savings` is what the plan draws on: a RetirementPlan::AccountLedger, or a
  # RetirementPlan::TaxedSavings for a plan with one pot. `health` is a
  # RetirementPlan::HealthCosts, for years with coverage.
  def initialize(years, taxes:, savings:, health: nil)
    @years = years
    @taxes = taxes
    @savings = savings
    @health = health
    @returned = {}
    @incomes = {}
  end

  # Each year's RetirementPlan::Stretches.
  def flows
    settle
    @flows
  end

  # Each year's RetirementPlan::Taxes::Bill, withdrawals included.
  def bills
    settle
    @bills
  end

  # The RetirementPlan::Taxes::Income a year's bill is on. A year that is not
  # whole has it as if it were.
  def income_in(year)
    settle
    @incomes.fetch(year)
  end

  private
    def settle
      return if @flows

      @flows, @bills = @years.map { |year| settle_year(year) }.transpose
    end

    # Starts from the tax on what comes in whatever the year needs: its income,
    # what the accounts earn and what has to come out of them.
    def settle_year(year)
      regular, extra = bills_with(year, [ RetirementPlan::Stretch.new(share: year.share) ])
      stretches = year.stretches(regular.due)

      if stretches.any? { |stretch| stretch.withdrawn.positive? }
        ROUNDS.times do |round|
          @unsubsidized = year.year if round == ROUNDS_WITH_SUBSIDY
          paid = regular.due + extra.due
          regular, extra = bills_with(year, stretches)
          stretches = year.stretches(regular.due, extra: extra.due)
          break if (regular.due + extra.due - paid).abs < BigDecimal("0.01")
        end
      end

      bill = regular + extra
      @savings.pass(year, stretches, bill: bill)
      [ stretches, bill ]
    end

    # The tax on a year with these months, and what its one-offs add to it. Part
    # of a year is taxed as its share of a whole one, but a one-off comes whole.
    # Its tax is then paid with it, not spread over the days left. In a whole
    # year they are taxed as one.
    def bills_with(year, stretches)
      return [ bill_on(year, year.income.drawing(@savings.taxed_part(stretches, year)), year.coverage), RetirementPlan::Taxes::Bill.zero ] if year.share == 1

      drawn = @savings.taxed_part(stretches.map { |stretch| stretch.with(one_off: 0) }, year)
      income = whole_year(year).drawing(drawn * (1 / year.share.to_f))
      coverage = year.coverage&.scaled(1 / year.share)
      bill = bill_on(year, income, coverage)
      return [ bill * year.share, RetirementPlan::Taxes::Bill.zero ] unless year.one_off_cost?

      with_one_off = @savings.taxed_part(stretches, year)
      [ bill * year.share, bill_on(year, income.drawing(with_one_off - drawn), coverage) - bill ]
    end

    # Keeps the income, also for the surcharges of later years: the last one
    # asked about is the one the year settles on.
    def bill_on(year, income, coverage)
      @incomes[year.year] = income
      bill = @taxes.bill(year.year, income)
      return bill unless @health

      @returned[year.year] = @taxes.returned(year.year, income)
      return bill unless coverage

      health = @health.bill(year.year, income, coverage, before: @returned[year.year - RetirementPlan::HealthCosts::LOOKBACK])
      bill + (@unsubsidized == year.year ? health.with(subsidy: BigDecimal("0")) : health)
    end

    def whole_year(year)
      year.share == 1 ? year.income : year.income.scaled(1 / year.share.to_f)
    end
end
