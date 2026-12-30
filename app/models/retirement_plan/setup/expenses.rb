# The lines the setup's spending screen starts from: the user's budget in Sure
# by category, else what their main plan spends, else typical amounts for a
# household like theirs. Which one it is, and so which lines there are, never
# depends on the answers; only the typical amounts do.
class RetirementPlan::Setup::Expenses
  # `estimate` is a month's amount, nil when there is nothing to go by.
  # `left_out` says why a budgeted amount is not the estimate: it is already in
  # the plan as a :loan, or as :saving or :tax.
  Line = Data.define(:key, :name, :hint, :estimate, :left_out) do
    def initialize(key:, name:, estimate:, hint: nil, left_out: nil)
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
        [ rent, *kept.sort_by { |line| -line.estimate }, unallocated, *left_out ].compact
      end
    end

    def groups
      @groups ||= BudgetCategory::Group.for(budget.budget_categories)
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
      groups.flat_map { |group| [ group.budget_category, *group.budget_subcategories ] }
        .any? { |line| line.budgeted_spending.positive? && housing?(line.category.name) }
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
          .map { |line| Line.new(key: line.id, name: line.name, estimate: line.annual_amount / 12) }
      else
        []
      end
    end

    def always_spent?(line)
      line.kind == "expense" && line.source == "manual" && line.currency == user.family.currency && line.every_years.nil? &&
        [ line.start_year, line.end_year, line.start_anchor, line.end_anchor ].none?
    end

    def typical_lines
      left_out = @setup.owns_home? ? :rent : :home_upkeep
      TYPICAL.keys.without(left_out).map { |name| typical_line(name) }
    end

    def typical_line(name, amount: typical(name))
      Line.new(key: name.to_s, name: I18n.t("planning.setups.expenses.#{name}.label"), hint: I18n.t("planning.setups.expenses.#{name}.hint"), estimate: amount)
    end

    def typical(name)
      amounts = TYPICAL.fetch(name)
      amounts[[ @setup.household_size, amounts.size ].min - 1] if @setup.in_dollars?
    end
end
