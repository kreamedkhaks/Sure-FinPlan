module PlanningHelper
  SHORT_UNITS = { billion: 1_000_000_000, million: 1_000_000, thousand: 1_000 }.freeze
  # Below this an amount is short enough written out.
  SHORT_FROM = 10_000

  # What an account does in the plan, in words.
  def planning_role_text(row)
    if row.role == :repayments && row.until_year
      t("planning.accounts.roles.repayments_until", year: row.until_year)
    else
      t("planning.accounts.roles.#{row.role}")
    end
  end

  # An amount to three figures, such as $1.21M or $395K: a plan's amounts are
  # estimates, and cents or even hundreds would read as more certain.
  def short_money(money)
    return money.format(precision: 0) if money.amount.abs < SHORT_FROM

    amount = money.amount.to_d.round(2 - Math.log10(money.amount.abs).floor)
    unit, size = SHORT_UNITS.find { |_, value| amount.abs >= value }
    scaled = Money.new(amount.to_d / size, money.currency)
    decimals = 2 - Math.log10(scaled.amount.abs).floor

    # The unit goes after the number, which some currencies follow with their symbol.
    scaled.format(precision: decimals, strip_insignificant_zeros: true)
      .sub(/\d(?=\D*\z)/) { |digit| "#{digit}#{t("planning.short_units.#{unit}")}" }
  end

  # A short amount that gives the exact one on hover and to screen readers.
  def short_money_tag(money)
    exact = format_money(money)
    tag.span(title: exact) do
      safe_join([ tag.span(short_money(money), aria: { hidden: true }), tag.span(exact, class: "sr-only") ])
    end
  end
end
