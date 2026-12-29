# The answers a user's main plan already gives, so that a later plan starts
# from them. Read from the plan's own lines, in the currency the setup asks in.
class RetirementPlan::Setup::CarriedOver
  def initialize(plan)
    @plan = plan
  end

  # As RetirementPlan::Setup takes them; nothing for a plan whose income comes
  # from the user's transactions.
  def answers
    return {} unless @plan.persisted? && @plan.own_income?

    {
      you: person("you", @plan.birth_year), partner: person("partner", @plan.partner_birth_year).merge(name: @plan.partner_name),
      with_partner: @plan.partner_birth_year.present?, children: @plan.children,
      tax_rate_percent: (salary("you") || salary("partner") || lines.find(&:income?))&.tax_rate_percent,
      **spending
    }
  end

  private
    # Lines keep the names the setup gave them. One the user renamed is not
    # known here, and its answer goes back to an estimate.
    def spending
      rent, total = %i[rent monthly_spending].map { |answer| spent_on(answer) }
      categories = RetirementPlan::Setup::CATEGORIES.keys.index_with { |answer| spent_on(answer) }
      return { rent: rent, monthly_spending: total }.compact if categories.values.none?

      # Left out of the plan is nothing spent, not an estimate.
      { rent: rent, split_spending: true, monthly_spending: categories.values.compact.sum, **categories.transform_values { |amount| amount || 0 } }.compact
    end

    def spent_on(answer)
      name = RetirementPlan::Setup.line_name(answer)
      monthly(lines.find { |line| line.kind == "expense" && line.source == "manual" && line.name == name })
    end

    def person(earner, born)
      return {} if born.nil?

      pay = salary(earner)
      bonus, pension, benefit = %w[bonus pension social_security].map { |type| line(earner, type) }
      away = pay&.start_year && pay.start_year > Date.current.year
      {
        birth_year: born, work_status: work_status(pay, away), back_to_work_age: (pay.start_year - born if away),
        salary: pay&.annual_amount, contribution_percent: pay&.contribution_rate_percent, match_percent: pay && pay.employer_rate * 100,
        bonus: bonus&.annual_amount, pension: monthly(pension), social_security: (monthly(benefit) if pay.nil?),
        retirement_age: stop_year(pay)&.-(born), end_age: (benefit&.end_year || @plan.birth_year + @plan.end_age) - born,
        social_security_age: benefit&.start_year&.-(born)
      }.compact
    end

    def work_status(pay, away)
      return "retired" if pay.nil?

      away ? "break" : "working"
    end

    def stop_year(pay)
      return if pay.nil?
      return @plan.retirement_date&.year if pay.end_at_retirement?

      pay.end_milestone ? pay.end_milestone.criteria.first&.year : pay.end_year&.+(1)
    end

    def salary(earner)
      line(earner, "salary")
    end

    def line(earner, type)
      lines.find { |line| line.earner == earner && line.income_type == type }
    end

    def monthly(line)
      line && line.annual_amount / 12
    end

    def lines
      @lines ||= @plan.streams.includes(end_milestone: :criteria).order(:created_at).select { |line| line.currency == @plan.user.family.currency }
    end
end
