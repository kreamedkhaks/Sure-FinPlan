# How one year of a plan comes to its tax: its RetirementPlan::Taxes::Bill, the
# `income` it is on, the `state` that taxes it, what the next dollar of income
# would pay, and a RetirementPlan::Taxes::Filled for each return.
RetirementPlan::TaxYear = Data.define(:year, :age, :state, :bill, :income, :next_rate, :returns) do
  # Of all that came in, untaxed parts included.
  def average_rate
    income.positive? ? bill.total.to_f / income : 0
  end

  # With the income and brackets in the money of another date, `level` times
  # which is this year's. The bill is in it already.
  def in_money_of(level)
    with(income: income / level, returns: returns.map { |filled|
      filled.with(deduction: filled.deduction / level, income: filled.income / level, gains: filled.gains / level,
                  income_bands: lowered(filled.income_bands, level), gains_bands: lowered(filled.gains_bands, level))
    })
  end

  private
    def lowered(bands, level)
      bands.map { |band| band.with(from: band.from / level, upto: band.upto && band.upto / level, amount: band.amount / level) }
    end
end
