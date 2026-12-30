# What a projection puts away and takes out each year once tax is paid, and the
# tax itself.
#
# Tax is paid in the year it is owed on. A withdrawal has to cover the tax it
# brings as well, so it is raised until it does.
class RetirementPlan::TaxedFlows
  # A year before tax: `parts`, the RetirementPlan::Stretch::Parts of the
  # `share` of the year it covers, `one_offs` what one-off payments bring in or
  # cost, and `income` its RetirementPlan::Taxes::Income. `workplace` goes into
  # workplace plans, the employer's part included, `untaxed` is what of it no
  # tax was paid on, and `growth` what the year grows by.
  Year = Data.define(:year, :parts, :one_offs, :income, :share, :workplace, :untaxed, :growth) do
    # Its months with a tax paid over them, and `extra` with its one-offs.
    def stretches(bill = 0, extra: 0)
      RetirementPlan::Stretch.year(parts, one_offs: one_offs - extra, bill: bill, workplace: workplace)
    end
  end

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

  private
    def settle
      return if @flows

      @flows, @bills = @years.map { |year| settle_year(year) }.transpose
    end

    # Starts from the tax on what comes in whatever the year needs: its income,
    # what the accounts earn and what has to come out of them.
    def settle_year(year)
      regular, extra = bills_with(year, [ RetirementPlan::Stretch.new(share: year.share) ])
      stretches = year.stretches(regular.total)

      if stretches.any? { |stretch| stretch.withdrawn.positive? }
        ROUNDS.times do
          paid = regular.total + extra.total
          regular, extra = bills_with(year, stretches)
          stretches = year.stretches(regular.total, extra: extra.total)
          break if (regular.total + extra.total - paid).abs < BigDecimal("0.01")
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
      return [ @taxes.bill(year.year, year.income.drawing(@savings.taxed_part(stretches, year))), RetirementPlan::Taxes::Bill.zero ] if year.share == 1

      drawn = @savings.taxed_part(stretches.map { |stretch| stretch.with(one_off: 0) }, year)
      income = whole_year(year).drawing(drawn * (1 / year.share.to_f))
      bill = @taxes.bill(year.year, income)
      return [ bill * year.share, RetirementPlan::Taxes::Bill.zero ] unless year.one_offs.negative?

      with_one_off = @savings.taxed_part(stretches, year)
      [ bill * year.share, @taxes.bill(year.year, income.drawing(with_one_off - drawn)) - bill ]
    end

    def whole_year(year)
      year.share == 1 ? year.income : year.income.scaled(1 / year.share.to_f)
    end
end
