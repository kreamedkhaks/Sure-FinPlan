# Amounts are nominal in the family's currency. Buy and sell at the start of
# a month. Pay the lender at each month end, starting in the purchase month.
class RetirementPlan::PurchaseSchedule < Data.define(:kind, :buy_on, :sell_on, :price, :loan, :term, :apr, :growth, :closing_cost, :annual_cost, :selling_cost, :assumptions, :buy_link, :sell_link, :end_link)
  # One that waits for the plan's milestones, as a RetirementPlan::Timeline
  # settles it: nothing at all until what it is bought with is reached.
  Pending = Data.define(:schedule, :earliest, :last_year) do
    def streams(moments)
      settled = schedule.settle(moments, earliest: earliest)
      settled ? settled.instances(last_year).flat_map { |one| one.streams(last_year: last_year) } : []
    end
  end

  # The first month a plan can still buy or sell in.
  def self.earliest(as_of)
    as_of.next_month.beginning_of_month
  end

  # The links are the milestones it is bought, sold and last replaced with, by
  # id, each in place of its date.
  def initialize(assumptions: {}, buy_link: nil, sell_link: nil, end_link: nil, **)
    super
  end

  def links
    [ buy_link, sell_link, end_link ].compact
  end

  def linked?
    links.any?
  end

  # When it is bought and sold, each nil where its milestone never comes. A
  # milestone already behind counts from `earliest`: what it buys isn't owned
  # yet, and still has to be paid for.
  def dates(moments, earliest:)
    [ [ buy_link, buy_on ], [ sell_link, sell_on ] ].map do |link, date|
      next date if link.nil?

      moment = moments[link] or next
      [ Date.new(*RetirementPlan::Timeline.date_of(moment.from).values), earliest ].max
    end
  end

  # With the dates its milestones give it; nil when it is never bought. A sale
  # that doesn't come after the purchase never happens.
  def settle(moments, earliest:)
    return self unless linked?

    bought, sold = dates(moments, earliest: earliest)
    return if bought.nil?

    sold = nil if sold && sold <= bought
    terms = end_link ? assumptions.merge("repeat_until" => moments[end_link]&.year).compact : assumptions
    with(buy_on: bought, sell_on: sold, assumptions: terms, buy_link: nil, sell_link: nil, end_link: nil)
  end

  def instances(last_year)
    result = [ self ]
    return result unless sell_on && assumptions["repeat_gap"].present?

    interval = elapsed_at(sell_on) + assumptions["repeat_gap"].to_i * 12
    return result unless interval.positive?

    stop = [ last_year, assumptions["repeat_until"].presence&.to_i ].compact.min
    while (date = result.last.buy_on >> interval).year <= stop
      scale = (1 + option(:repeat_scale) / 100)**result.size
      terms = assumptions.dup
      RetirementPlan::Purchase::AMOUNTS.each do |field|
        terms[field.to_s] = option(field) * scale if terms.key?(field.to_s)
      end
      result << with(buy_on: date, sell_on: result.last.sell_on >> interval, price: price * scale, loan: loan * scale,
        closing_cost: closing_cost * scale, selling_cost: selling_cost * scale, annual_cost: annual_cost * scale, assumptions: terms)
    end
    result
  end

  def upfront
    price - loan + closing_cost
  end

  def payment
    return [ option(:monthly_payment), loan * (1 + monthly_rate) ].min if custom_payment?
    return loan / months if apr.zero?

    loan * monthly_rate / (1 - factor(-months))
  end

  def payoff_months
    return months unless custom_payment?
    return 0 if payment <= loan * monthly_rate
    return (loan.to_d / payment).ceil if apr.zero?

    # Round away floating point noise for payments that clear a whole month.
    ratio = (loan * monthly_rate / payment).to_f
    return 0 if ratio >= 1

    (-Math.log(1 - ratio) / Math.log(1 + monthly_rate.to_f)).round(8).ceil
  end

  def balance(elapsed)
    if custom_payment?
      return 0.to_d if elapsed >= payoff_months
      return loan - elapsed * payment if apr.zero?

      return loan * factor(elapsed) - payment * (factor(elapsed) - 1) / monthly_rate
    end
    return 0.to_d if elapsed >= months || loan.zero?
    return loan * (months - elapsed) / months if apr.zero?

    payment * (1 - factor(elapsed - months)) / monthly_rate
  end

  def value(elapsed)
    initial = assumptions["market_value"].presence&.to_d || price
    grown = elapsed.zero? ? initial : initial * (1 + growth.to_d / 100).power(elapsed.to_d / 12, 20)
    grown.clamp(option(:minimum), assumptions["maximum"].presence&.to_d)
  end

  def held_at?(date)
    date >= buy_on && (!sell_on || date < sell_on)
  end

  def elapsed_at(date)
    (date.year - buy_on.year) * 12 + date.month - buy_on.month
  end

  def proceeds
    elapsed = elapsed_at(sell_on)
    value(elapsed) * (1 - option(:broker_fee) / 100) - balance(elapsed) - selling_cost
  end

  def streams(last_year: nil)
    lines = [ event(buy_on, -upfront) ]
    last = sell_on&.prev_month
    fixed = annual_cost + option(:monthly_dues) * 12
    lines << expense(fixed, last) if fixed.positive?
    rental = assumptions.fetch("rent_enabled") { assumptions["usage"] == "rental" ? "1" : "0" }
    if rental == "1" && option(:monthly_rent).positive?
      treatment = RetirementPlan::Taxes::Treatment.new(kind: :other, earner: 0, counted_share: 1, untaxed_share: 0)
      lines << RetirementPlan::Simulation::Stream.new(kind: :income, treatment: treatment, annual_amount: option(:monthly_rent) * 12,
        indexed: false, start_year: buy_on.year, start_month: buy_on.month, end_year: last&.year, end_month: last&.month)
    end
    lines.concat(annual_charges(last, last_year))
    if loan.positive?
      final = buy_on >> (payoff_months - 1)
      regular_end = custom_payment? ? final.prev_month : final
      lines << expense(payment * 12, [ last, regular_end ].compact.min) if regular_end >= buy_on
      if custom_payment? && (!last || last >= final)
        lines << expense(balance(payoff_months - 1) * (1 + monthly_rate) * 12, final, final)
      end
    end
    lines << event(sell_on, proceeds) if sell_on
    lines.compact
  end

  private
    def custom_payment?
      loan.positive? && assumptions["monthly_payment"].present?
    end

    def option(key)
      assumptions[key.to_s].to_d
    end

    # Reprice the annual costs on each anniversary, with partial years prorated by the simulation.
    def annual_charges(last, last_year)
      rate = option(:maintenance) + option(:insurance) + option(:improvement)
      tax = option(:property_tax)
      return [] if rate.zero? && tax.zero?

      finish = [ last, Date.new(last_year || buy_on.year + 120, 12, 1) ].compact.min
      assessed = assumptions["assessed_value"].presence&.to_d || value(0)
      (0..(finish.year - buy_on.year)).filter_map do |n|
        start = buy_on.next_year(n)
        next if start > finish

        market = value(n * 12)
        if n.positive?
          target = assumptions["assessed_value"] ? assessed * (1 + growth.to_d / 100) : market
          cap = assumptions["assessment_cap"].presence&.to_d
          assessed = cap ? [ target, assessed * (1 + cap / 100) ].min : target
        end
        amount = (market * rate + assessed * tax) / 100
        expense(amount, [ finish, start.next_year.prev_month ].min, start) if amount.positive?
      end
    end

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

    def expense(amount, last, start = buy_on)
      RetirementPlan::Simulation::Stream.new(kind: :expense, annual_amount: amount, indexed: false, flexible_percent: 0,
        start_year: start.year, start_month: start.month, end_year: last&.year, end_month: last&.month)
    end
end
