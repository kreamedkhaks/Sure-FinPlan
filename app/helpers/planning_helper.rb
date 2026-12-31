module PlanningHelper
  SHORT_UNITS = { billion: 1_000_000_000, million: 1_000_000, thousand: 1_000 }.freeze
  # Below this an amount is short enough written out.
  SHORT_FROM = 10_000

  # What a plan is called: its own name, "Main plan" for a main one without
  # one, and a What If by the plan it is of.
  def plan_name(plan)
    if plan.what_if?
      t("planning.plans.what_if_of", name: plan_name(plan.baseline))
    else
      plan.name || t("planning.plans.main")
    end
  end

  # What an account does in the plan, in words.
  def planning_role_text(row, plan:)
    if row.role == :repayments && row.until_year
      t("planning.accounts.roles.repayments_until", year: row.until_year)
    elsif row.role == :net_worth
      t("planning.accounts.roles.net_worth", terms: net_worth_terms_text(row.account, plan).downcase_first)
    else
      t("planning.accounts.roles.#{row.role}")
    end
  end

  # What a tax strategy does, from a plan's settings for it. One switched off
  # does nothing.
  def tax_strategy_name(settings)
    converts, shields, bracket = settings.values_at("strategy_converts", "strategy_shields", "strategy_bracket")
    does = { [ true, true ] => "both", [ true, false ] => "converts", [ false, true ] => "shields" }[[ converts, shields ]] if bracket && settings["strategy_on"] != false
    does ? t("retirement_plans.optimizer.names.#{does}", rate: bracket) : t("retirement_plans.optimizer.no_strategy")
  end

  # What sets a strategy apart from others of the same name, and its withdrawal
  # order where that isn't the plan's own; nil without any.
  # @param settings [Hash] as in RetirementPlan::Optimizer::Try
  # @param usual_order [Array<String>] the plan's own
  def tax_strategy_details(settings, plan:, usual_order:)
    age, cap, subsidy, surcharge, order = settings.values_at("conversions_until_age", "conversions_yearly_cap", "strategy_subsidy_limit", "strategy_surcharge_tier", "withdrawal_order")
    parts = []
    if settings["strategy_bracket"] && settings["strategy_on"] != false
      parts << t("retirement_plans.optimizer.until_age", age: age) if age
      parts << t("retirement_plans.optimizer.yearly_cap", amount: Money.new(cap.round, plan.user.family.currency).format(precision: 0)) if cap
      parts << t("retirement_plans.optimizer.gains_limit") if settings["strategy_gains_limit"]
      parts << t("retirement_plans.optimizer.subsidy_limit", limit: subsidy) if subsidy
      parts << t("retirement_plans.optimizer.surcharge_tiers.#{surcharge}") if surcharge
    end
    parts << withdrawal_order_text(order, plan) if order != usual_order
    parts.join(". ").presence
  end

  # The types of money the plan has, first to last.
  def withdrawal_order_text(order, plan)
    return t("retirement_plans.optimizer.usual_order") if order.empty?

    held = plan.account_pool(as_of: Date.current).pool.pots.map(&:source) | [ :tax_free ]
    names = order.map(&:to_sym).select { |source| source.in?(held) }.map { |source| t("retirement_plans.withdrawal_order.sources.#{source}") }
    t("retirement_plans.optimizer.order", order: names.join(", "))
  end

  # The names of the accounts that fund a plan, by id.
  def plan_account_names(plan)
    plan.user.family.accounts.where(id: plan.funding_account_ids).pluck(:id, :name).to_h
  end

  # A plan's rate, without zeros it does not need: 7%, 0.1%.
  def plan_percentage(rate)
    number_to_percentage(rate * 100, precision: 2, strip_insignificant_zeros: true)
  end

  # The same cost of a home in the unit it wasn't entered in.
  def home_cost_hint(home, cost)
    return if home.share_of_value(cost).nil?

    if home.percent?(cost)
      t("planning.homes.cost.a_month", amount: Money.new(home.month_of(cost), home.account.currency).format(precision: 0))
    else
      t("planning.homes.cost.of_value", rate: plan_percentage(home.share_of_value(cost)))
    end
  end

  # How an account is treated in the plan, where it is not as any other; blank
  # where it is. `setting` is nil for one without its own.
  def account_terms_text(account, plan:, setting: nil)
    growth = setting&.growth_rate || (plan.usual_growth_rate(account) if plan.growth_by_type?)
    parts = []
    parts << t("planning.accounts.terms_text.growth", rate: plan_percentage(growth)) if growth
    access = setting&.access_terms || RetirementPlan::AccountSuggestion.new(account).access
    parts << t("planning.accounts.terms_text.fee", rate: plan_percentage(setting.fee_rate)) if setting&.fee_rate&.positive?
    parts << t("planning.accounts.terms_text.#{access.kind}", age: age_text(access.age), rate: plan_percentage(access.penalty_rate)) unless access.kind == "open"
    parts.join(" · ")
  end

  # What goes for an account of its kind, beside the choice of when its money
  # can be used.
  def usual_access_text(setting)
    access = setting.suggestion.access
    t("planning.account_settings.edit.usual_access.#{access.kind}", age: age_text(access.age), rate: plan_percentage(access.penalty_rate))
  end

  # An age in years, which can end in a half: 59½.
  def age_text(age)
    age.to_i == age ? age.to_i.to_s : "#{age.to_i}½" if age
  end

  # What each step of an account's panel is set to, in words.
  def account_setting_step_texts(setting)
    access = setting.access_terms
    {
      "access" => access.kind == "open" ? t("planning.account_settings.edit.accesses.open") : t("planning.accounts.terms_text.#{access.kind}", age: age_text(access.age), rate: plan_percentage(access.penalty_rate)),
      "tax" => setting.paid_in ? t("planning.account_settings.edit.paid_in_text", amount: Money.new(setting.paid_in, setting.account.currency).format(precision: 0)) : t("planning.account_settings.edit.usual_tax")
    }
  end

  # The same for a property's.
  def home_step_texts(home)
    costs = home.yearly_costs
    {
      "costs" => costs.positive? ? t("planning.homes.edit.a_year", amount: Money.new(costs, home.account.currency).format(precision: 0)) : t("planning.panel.none"),
      "replaces" => t("planning.homes.edit.replaced", count: home.replaced.size)
    }
  end

  # What a new loan's repayments come to, in words.
  def belonging_repayments_text(belonging)
    return t("planning.belongings.form.not_counted") if belonging.asks_terms? && !belonging.repayments?

    line = belonging.repayment
    return t("planning.belongings.form.needs_terms") if line.nil?

    t("planning.homes.edit.a_month", amount: Money.new(line[:annual_amount] / 12, line[:currency]).format(precision: 0))
  end

  # An account's icon on every page of the plan: what funds it has its type's,
  # and the rest what it is among the assets.
  def plan_account_icon(account)
    funding = !account.accountable_type.in?(RetirementPlan::Belonging::TYPES)
    funding ? account.accountable.icon : RetirementPlan::Belonging.kind_of(account).icon
  end

  # A retirement account has one owner.
  def account_owner_options(setting, plan:)
    owners = setting.suggestion.kind == :retirement ? %w[you partner] : RetirementPlan::AccountSetting::OWNERS
    owners.map { |owner| [ (plan.partner_name.presence if owner == "partner") || t("planning.account_settings.edit.owners.#{owner}"), owner ] }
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

  # How RetirementPlan::NetWorth projects an account the plan does not fund from.
  def net_worth_terms_text(account, plan)
    case account.accountable_type
    when "Property"
      rate = plan.home_growth_rate(account.id)
      rate ? t("planning.accounts.net_worth_terms.property_growing", rate: plan_percentage(rate)) : t("planning.accounts.net_worth_terms.property")
    when "Vehicle"
      t("planning.accounts.net_worth_terms.vehicle", rate: number_to_percentage(RetirementPlan::NetWorth::VEHICLE_DEPRECIATION * 100, precision: 0))
    when "Loan" then t("planning.accounts.net_worth_terms.unpaid_loan")
    else t("planning.accounts.net_worth_terms.steady")
    end
  end
end
