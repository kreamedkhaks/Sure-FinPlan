# The answers a user's main plan already gives, so that a later plan starts
# from them. Read from the plan's own lines, in the currency the setup asks in.
class RetirementPlan::Setup::CarriedOver
  def initialize(plan)
    @plan = plan
  end

  # As RetirementPlan::Setup takes them.
  def answers
    { **rates, **people }
  end

  private
    # A plan from before growth was asked for has only defaults to give.
    def rates
      return {} unless @plan.persisted? && @plan.growth_by_type?

      stored = RetirementPlan::TypeGrowth::STORED.to_h { |type| [ :"#{type}_growth_percent", @plan.public_send(:"#{type}_growth_rate_percent") ] }
      { inflation_percent: @plan.inflation_rate_percent, brokerage_growth_percent: @plan.expected_annual_return_percent, **stored }
    end

    # Nothing for a plan whose income comes from the user's transactions.
    def people
      return {} unless @plan.persisted? && @plan.own_income?

      {
        you: person("you", @plan.birth_year, @plan.birth_month), partner: person("partner", @plan.partner_birth_year, @plan.partner_birth_month).merge(name: @plan.partner_name),
        with_partner: @plan.partner_birth_year.present?, children: @plan.children,
        state: @plan.tax_state, place: @plan.tax_place, local_rate_percent: @plan.tax_local_rate&.*(100), **married,
        tax_rate_percent: ((salary("you") || salary("partner") || lines.find(&:income?))&.tax_rate_percent unless @plan.tax_by_bracket?)
      }
    end

    # A plan from before these were asked doesn't say.
    def married
      @plan.tax_by_bracket? ? { married: @plan.tax_joint? } : {}
    end

    def person(earner, born, birth_month)
      return {} if born.nil?

      pay = salary(earner)
      bonus, pension, benefit = %w[bonus pension social_security].map { |type| line(earner, type) }
      away = pay&.start_year && pay.start_year > Date.current.year
      {
        birth_year: born, birth_month: birth_month, work_status: work_status(pay, away), back_to_work_age: (pay.start_year - born if away),
        salary: pay&.annual_amount, contribution_percent: pay&.contribution_rate_percent, match_percent: pay && pay.employer_rate * 100,
        **bonus_answers(pay, bonus), pension: monthly(pension), social_security: (monthly(benefit) if pay.nil?),
        retirement_age: stop_year(pay)&.-(born), end_age: (benefit&.end_year || @plan.birth_year + @plan.end_age) - born,
        social_security_age: benefit&.start_year&.-(born)
      }.compact
    end

    def bonus_answers(pay, standalone)
      if standalone
        { bonus: standalone.annual_amount + (pay&.annual_bonus || 0), bonus_kind: "amount", include_bonus: false }
      elsif pay
        { bonus: pay.bonus, bonus_kind: pay.bonus_kind, include_bonus: pay.include_bonus }
      else
        {}
      end
    end

    def work_status(pay, away)
      return "retired" if pay.nil?

      away ? "break" : "working"
    end

    def stop_year(pay)
      return if pay.nil?
      return @plan.retirement_date&.year if pay.end_at_retirement?

      return pay.end_milestone.criteria.first&.year if pay.end_milestone

      pay.end_year && Date.new(pay.end_year, pay.end_month || 12, 1).next_month.year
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
