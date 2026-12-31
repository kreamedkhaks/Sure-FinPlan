# What the user saves a year until retirement, when that changes along the way:
# pay that outgrows inflation or falls behind it, a stretch on part of it, and
# loans paid off before then. RetirementPlan::Projection#annual_contribution
# is the same figure for a plan where nothing changes.
#
# Pure, like RetirementPlan::Simulation, which asks it for each year.
#
# With no savings rate set, pay less today's spending is saved, so a raise is
# saved whole and a part-time year is short by all the pay it loses: below
# zero, the portfolio makes up the rest. A set savings rate is that share of
# whatever the year's pay is.
#
# `annual_expenses` has the loan repayments in it. The year after a loan's last
# one, that money is saved too, at the repayment's own amount, but never more
# than `loan_payments`, what the tracked spending holds of them: a repayment
# Sure does not see in the spending was never taken off the savings.
class RetirementPlan::Savings
  Repayment = Data.define(:annual_amount, :end_year)
  # From the start of a month of one year to the end of a month of another. The
  # links tie either end to a milestone, as those of a
  # RetirementPlan::Simulation::Stream do. Once settled, no `to` runs on.
  PartTime = Data.define(:share, :from, :to, :from_month, :to_month, :from_link, :to_link) do
    def initialize(share:, from: nil, to: nil, from_month: nil, to_month: nil, from_link: nil, to_link: nil) = super

    def linked?
      from_link.present? || to_link.present?
    end

    # With the months its milestones give it; nil when it never starts.
    def settle(moments)
      timeline = RetirementPlan::Timeline
      starts = from_link ? timeline.start_of(from_link, moments) : timeline.month_at(from, from_month || 1)
      return if starts.nil?

      ends = to_link ? timeline.end_of(to_link, moments) : timeline.month_at(to, to_month || 12)
      first, last = timeline.edge_of(:start, starts), timeline.edge_of(:end, ends)
      self.class.new(share: share, from: first[:start_year], from_month: first[:start_month], to: last[:end_year], to_month: last[:end_month])
    end

    # In a month, or of a whole year.
    def share_in(year, month = nil)
      return share_in_month(year, month) if month || whole_years?

      (1..12).sum(BigDecimal("0")) { |one| share_in_month(year, one) } / 12
    end

    private
      def whole_years?
        (from_month || 1) == 1 && (to_month || 12) == 12
      end

      def share_in_month(year, month)
        month ||= 1
        at = year * 12 + month
        at >= from * 12 + (from_month || 1) && (to.nil? || at <= to * 12 + (to_month || 12)) ? share : 1
      end
  end

  attr_reader :pay_growth_rate

  def initialize(annual_income:, annual_expenses:, savings_rate: nil, pay_growth_rate: 0, part_time: nil, repayments: [], loan_payments: 0)
    @annual_income = annual_income.to_d
    @annual_expenses = annual_expenses.to_d
    @savings_rate = savings_rate&.to_d
    @pay_growth_rate = pay_growth_rate.to_d
    @part_time = part_time
    @repayments = repayments
    @loan_payments = loan_payments.to_d
  end

  # Whether any year saves other than today's figure kept up with inflation.
  def changes?
    @annual_income.positive? && (!pay_growth_rate.zero? || @part_time.present? || (@repayments.any? && @loan_payments.positive?))
  end

  # `inflation` and `pay_growth` carry an amount in today's money, and today's
  # pay, to the year.
  def in_year(year, inflation:, pay_growth:)
    full_pay = @annual_income * pay_growth
    worked = @part_time ? @part_time.share_in(year) : 1
    freed = freed_by(year)
    return full_pay * worked * @savings_rate + freed if @savings_rate

    # Spending over full pay is not drawn from the portfolio, as today's
    # savings are never below zero. The pay a part-time year loses is.
    [ full_pay - @annual_expenses * inflation + freed, 0 ].max - full_pay * (1 - worked)
  end

  # The same pay and loans at another savings rate: the spending it leaves is
  # today's, unless a rate is set, which then moves instead.
  def at_rate(rate)
    options = @savings_rate ? { savings_rate: rate, annual_expenses: @annual_expenses } : { annual_expenses: @annual_income * (1 - rate) }
    self.class.new(annual_income: @annual_income, pay_growth_rate:, part_time: @part_time,
                   repayments: @repayments, loan_payments: @loan_payments, **options)
  end

  private
    def freed_by(year)
      [ @repayments.sum(BigDecimal("0")) { |repayment| year > repayment.end_year ? repayment.annual_amount : 0 }, @loan_payments ].min
    end
end
