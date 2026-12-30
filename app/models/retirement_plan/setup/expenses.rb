# The lines the setup's spending screen starts from: the user's budget in Sure
# by category, else what their main plan spends, else typical amounts for a
# household like theirs. Which one it is, and so which lines there are, never
# depends on the answers; only the typical amounts do.
class RetirementPlan::Setup::Expenses
  # `estimate` is a month's amount, nil when there is nothing to go by.
  # `left_out` says why a budgeted amount is not the estimate: it is already in
  # the plan as a :loan, or as :saving or :tax. `home_cost` is which cost of
  # owning `account` a line is, and `home_rate` the share of its value the
  # estimate stands for.
  Line = Data.define(:key, :name, :hint, :estimate, :left_out, :home_cost, :account, :home_rate) do
    def initialize(key:, name:, estimate:, hint: nil, left_out: nil, home_cost: nil, account: nil, home_rate: nil)
      super
    end
  end

  TYPICAL = Rails.application.config_for(:us_household_spending)

  # Categories people name themselves, by what their words say.
  HOUSING = /mortgage|\brent\b/i
  LOANS = { auto: /\b(car|auto|vehicle) (payments?|loans?|finance)\b/i, student: /\bstudent loans?\b/i, any: /\b(loans?|debts?)\b/i }.freeze
  SAVING = /\b(savings?|invest(ing|ments?)?|401\(?k\)?|ira|brokerage)\b/i
  INCOME_TAX = /\bincome tax(es)?\b/i

  def initialize(setup)
    @setup = setup
  end

  def basis
    return :budget if budget
    return :main_plan if main_plan_lines.any?

    :typical if @setup.in_dollars?
  end

  def lines
    return budget_lines if budget
    return main_plan_lines if main_plan_lines.any?

    typical_lines
  end

  # The budget in force, or the nearest to it one was set for.
  def budget
    return @budget if defined?(@budget)

    as_of = @setup.as_of
    set = user.family.budgets.where(currency: user.family.currency).where("budgeted_spending > 0")
    @budget = budget_owners.lazy.filter_map do |owner|
      set.where(user_id: owner).min_by { |budget| (budget.start_date..budget.end_date).cover?(as_of) ? 0 : (budget.start_date - as_of).abs }
    end.first
  end

  private
    def user
      @setup.user
    end

    def budget_owners
      return [ nil ] unless user.family.personal_budgets?

      user.family.household_budget_enabled? ? [ user.id, nil ] : [ user.id ]
    end

    def budget_lines
      @budget_lines ||= begin
        kept, left_out = groups.flat_map { |group| lines_of(group) }.partition { |line| line.left_out.nil? }
        rent = typical_line(:rent, amount: 0) unless @setup.owns_home? || names_housing?
        [ rent, *kept.sort_by { |line| -line.estimate }, unallocated, *through_mortgage, *left_out ].compact
      end
    end

    def groups
      @groups ||= BudgetCategory::Group.for(budget.budget_categories)
    end

    # The property tax and insurance in a budgeted mortgage payment, which is
    # left out for the loan's own repayments. None where the budget names them.
    def through_mortgage
      loans = @setup.loans.select { |loan| loan[:account].accountable.subtype.in?(%w[mortgage home_equity]) }
      return [] if @setup.home.nil? || loans.empty? || loans.any? { |loan| loan[:currency] != user.family.currency }

      costs = RetirementPlan::HomeCosts.through_mortgage(paid: budgeted_housing, repayment: loans.sum { |loan| loan[:annual_amount] } / 12, usual: usual_home_costs)
      named = budgeted_lines.filter_map { |line| RetirementPlan::HomeCosts.named(line.category.name) }
      costs.except(*named).map { |cost, amount| home_line(cost, amount, hint: "through_mortgage") }
    end

    def budgeted_housing
      groups.sum do |group|
        next whole_of(group) if housing?(group.budget_category.category.name)

        group.budget_subcategories.select { |sub| housing?(sub.category.name) }.sum(&:budgeted_spending)
      end
    end

    def budgeted_lines
      groups.flat_map { |group| [ group.budget_category, *group.budget_subcategories ] }.select { |line| line.budgeted_spending.positive? }
    end

    def usual_home_costs
      home = @setup.home
      return {} if home.nil? || home.currency != user.family.currency

      RetirementPlan::HomeCosts.usual(value: home.balance, currency: home.currency, state: @setup.state)
    end

    def home_line(cost, amount, hint: "usual")
      Line.new(key: "home_#{cost}", name: RetirementPlan::HomeCosts.name_of(cost), estimate: amount, home_cost: cost, account: @setup.home,
               home_rate: RetirementPlan::HomeCosts.rate_of(amount, value: @setup.home.balance),
               hint: I18n.t("planning.setups.expenses.home_costs.#{hint}", home: @setup.home.name))
    end

    # A parent's amount has its subcategories' in it. One that is left out is
    # taken out of it, onto a line of its own.
    def lines_of(group)
      whole = whole_of(group)
      return [] unless whole.positive?

      category = group.budget_category.category
      if (reason = reason_to_leave_out(category))
        return [ Line.new(key: category.id, name: category.name, estimate: 0, left_out: reason) ]
      end

      funded = group.budget_subcategories.select { |sub| sub.budgeted_spending.positive? }
      out, kept = funded.partition { |sub| reason_to_leave_out(sub.category) }
      rest = whole - out.sum(&:budgeted_spending)
      lines = out.map { |sub| Line.new(key: sub.category_id, name: sub.category.name, estimate: 0, left_out: reason_to_leave_out(sub.category)) }
      lines << Line.new(key: category.id, name: category.name, hint: kept.map { |sub| sub.category.name }.to_sentence.presence, estimate: rest) if rest.positive?
      lines
    end

    def whole_of(group)
      [ group.budget_category.budgeted_spending, group.budget_subcategories.sum(&:budgeted_spending) ].max
    end

    # What the budget has beyond its categories, or all of it without any.
    def unallocated
      amount = budget.budgeted_spending - groups.sum { |group| whole_of(group) }
      return unless amount.positive?

      only = groups.none? { |group| whole_of(group).positive? }
      Line.new(key: "unallocated", estimate: amount, name: I18n.t(only ? "retirement_plans.streams.seeded.living_costs" : "planning.setups.expenses.unallocated.label"))
    end

    def reason_to_leave_out(category)
      name = category.name
      return (:loan if owes?("mortgage", "home_equity")) if housing?(name)
      return :saving if default?(name, "savings_and_investments") || Category.all_investment_contributions_names.include?(name) || name.match?(SAVING)
      return :tax if default?(name, "taxes") || name.match?(INCOME_TAX)
      return (:loan if owes?("auto")) if name.match?(LOANS[:auto])
      return (:loan if owes?("student")) if name.match?(LOANS[:student])

      :loan if (default?(name, "loan_payments") || name.match?(LOANS[:any])) && @setup.loans.any?
    end

    def housing?(name)
      default?(name, "mortgage_rent") || name.match?(HOUSING)
    end

    def names_housing?
      budgeted_lines.any? { |line| housing?(line.category.name) }
    end

    # Whether a category still has the name Sure gave it, in any language.
    def default?(name, key)
      LanguagesHelper::SUPPORTED_LOCALES.any? { |locale| I18n.t("models.category.defaults.#{key}", locale: locale) == name }
    end

    def owes?(*subtypes)
      @setup.loans.any? { |loan| loan[:account].accountable.subtype.in?(subtypes) }
    end

    # Spending the main plan has every year. What starts or ends in it stays
    # with it, as a month's amount would run on for good.
    def main_plan_lines
      @main_plan_lines ||= if @setup.filled_in?
        @setup.base.streams.order(:created_at).select { |line| always_spent?(line) }
          .map { |line| Line.new(key: line.id, name: line.name, estimate: line.current_annual_amount / 12, home_cost: (line.home_cost if line.account), account: line.account, home_rate: line.home_rate) }
      else
        []
      end
    end

    def always_spent?(line)
      line.kind == "expense" && line.source.in?(%w[manual seeded_home]) && line.currency == user.family.currency && line.every_years.nil? &&
        [ line.start_year, line.end_year, line.start_anchor, line.end_anchor ].none?
    end

    def typical_lines
      home = usual_home_costs.map { |cost, amount| home_line(cost, amount) }
      left_out = [ (:rent if @setup.owns_home?), (:home_upkeep if home.any? || !@setup.owns_home?) ]
      [ *home, *TYPICAL.keys.without(*left_out).map { |name| typical_line(name) } ]
    end

    def typical_line(name, amount: typical(name))
      Line.new(key: name.to_s, name: I18n.t("planning.setups.expenses.#{name}.label"), hint: I18n.t("planning.setups.expenses.#{name}.hint"), estimate: amount)
    end

    def typical(name)
      amounts = TYPICAL.fetch(name)
      amounts[[ @setup.household_size, amounts.size ].min - 1] if @setup.in_dollars?
    end
end
