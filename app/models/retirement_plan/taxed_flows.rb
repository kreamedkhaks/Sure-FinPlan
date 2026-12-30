# What a projection puts away and takes out each year once tax is paid, and the
# tax itself.
#
# Tax is paid in the year it is owed on. A withdrawal has to cover the tax it
# brings as well, so it is raised until it does.
class RetirementPlan::TaxedFlows
  # A year before tax: `net` is what recurring income leaves after recurring
  # spending, `one_offs` what one-off payments bring in or cost, and `income`
  # the RetirementPlan::Taxes::Income of the `share` of the year it covers.
  # `workplace` goes into workplace plans, the employer's part included, and
  # `untaxed` is what of it no tax was paid on.
  Year = Data.define(:year, :net, :one_offs, :income, :share, :workplace, :untaxed, :growth)

  # Withdrawals settle to the cent within a few rounds: each adds only the tax
  # on the last one's increase.
  ROUNDS = 60

  # `savings` is what the plan draws on: a RetirementPlan::AccountLedger, or a
  # RetirementPlan::TaxedSavings for a plan with one pot.
  def initialize(years, taxes:, savings:)
    @years = years
    @taxes = taxes
    @savings = savings
  end

  # Each year's [contribution, withdrawal].
  def flows
    settle
    @flows
  end

  # Each year's RetirementPlan::Taxes::Bill, withdrawals included.
  def bills
    settle
    @bills
  end

  # Tax on the year's income alone, before any withdrawal.
  def bill_on_income(year)
    @taxes.bill(year.year, whole_year(year)) * year.share
  end

  private
    def settle
      return if @flows

      @flows, @bills = @years.map { |year| settle_year(year) }.transpose
    end

    def settle_year(year)
      bill = bill_on_income(year)
      contribution, recurring, one_off = RetirementPlan::Simulation.split(year.net - bill.total, year.one_offs)
      withdrawal, bill = cover(year, bill, recurring, one_off) if recurring + one_off > 0
      withdrawal ||= BigDecimal("0")

      @savings.pass(year, withdrawal: withdrawal, contribution: contribution, bill: bill)
      [ [ contribution, withdrawal ], bill ]
    end

    def cover(year, on_income, recurring, one_off)
      needed = recurring + one_off
      withdrawal = needed
      bill = on_income
      ROUNDS.times do
        raised = withdrawal / needed
        bill = bill_with(year, recurring * raised, one_off * raised)
        covering = needed + bill.total - on_income.total
        settled = (covering - withdrawal).abs < BigDecimal("0.01")
        withdrawal = covering
        break if settled
      end
      [ withdrawal, bill ]
    end

    # Part of a year is taxed as its share of a whole one. A one-off comes
    # whole, so its tax is what it adds.
    def bill_with(year, recurring, one_off)
      income, gains = @savings.taxed_part(recurring, year.year)
      regular = drawing(whole_year(year), income / year.share.to_f, gains / year.share.to_f)
      bill = @taxes.bill(year.year, regular)
      return bill * year.share if one_off.zero?

      with_one_off = @savings.taxed_part(recurring + one_off, year.year)
      bill * year.share + (@taxes.bill(year.year, drawing(regular, with_one_off.first - income, with_one_off.last - gains)) - bill)
    end

    def drawing(income, withdrawals, gains)
      income.with(withdrawals: income.withdrawals + withdrawals, gains: income.gains + gains)
    end

    def whole_year(year)
      year.share == 1 ? year.income : year.income.scaled(1 / year.share.to_f)
    end
end
