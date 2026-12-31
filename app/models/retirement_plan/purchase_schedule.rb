# Amounts are nominal in the family's currency. Buy and sell at the start of
# a month. Pay the lender at each month end, starting in the purchase month.
class RetirementPlan::PurchaseSchedule < Data.define(:kind, :buy_on, :sell_on, :price, :loan, :term, :apr, :growth, :closing_cost, :annual_cost, :selling_cost)
  def upfront
    price - loan + closing_cost
  end

  def payment
    return loan / months if apr.zero?

    loan * monthly_rate / (1 - factor(-months))
  end

  def balance(elapsed)
    return 0.to_d if elapsed >= months || loan.zero?
    return loan * (months - elapsed) / months if apr.zero?

    payment * (1 - factor(elapsed - months)) / monthly_rate
  end

  def value(elapsed)
    return price if elapsed.zero?

    price * (1 + growth.to_d / 100).power(elapsed.to_d / 12, 20)
  end

  def held_at?(date)
    date >= buy_on && (!sell_on || date < sell_on)
  end

  def elapsed_at(date)
    (date.year - buy_on.year) * 12 + date.month - buy_on.month
  end

  def proceeds
    elapsed = elapsed_at(sell_on)
    value(elapsed) - balance(elapsed) - selling_cost
  end

  def streams
    lines = [ event(buy_on, -upfront) ]
    last = sell_on&.prev_month
    lines << expense(annual_cost, last) if annual_cost.positive?
    lines << expense(payment * 12, [ last, buy_on >> (months - 1) ].compact.min) if loan.positive?
    lines << event(sell_on, proceeds) if sell_on
    lines.compact
  end

  private
    def months
      term * 12
    end

    def monthly_rate
      apr.to_d / 1200
    end

    def factor(n)
      (1 + monthly_rate).power(n, 32)
    end

    def event(date, amount)
      return if amount.zero?

      RetirementPlan::Simulation::Stream.new(kind: amount.positive? ? :one_off_income : :one_off,
        annual_amount: amount.abs, start_year: date.year, start_month: date.month, indexed: false)
    end

    def expense(amount, last)
      RetirementPlan::Simulation::Stream.new(kind: :expense, annual_amount: amount, indexed: false, flexible_percent: 0,
        start_year: buy_on.year, start_month: buy_on.month, end_year: last&.year, end_month: last&.month)
    end
end
