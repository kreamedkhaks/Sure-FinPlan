# What health insurance is likely to cost the people of a plan a month, in
# today's money, for a line that has no price yet.
class RetirementPlan::PremiumEstimate
  MARKETPLACE = RetirementPlan::HealthCosts::MARKETPLACE
  MEDICARE = RetirementPlan::HealthCosts::MEDICARE

  # `monthly` for `people`, and what it grows by a year on top of inflation.
  Price = Data.define(:monthly, :growth_rate, :people)

  def initialize(plan, as_of:)
    @plan = plan
    @as_of = as_of
  end

  # The usual benchmark plan, for everyone too young for Medicare. Nil without
  # an age, or outside the United States' dollars.
  def marketplace
    ages = ages_today.select { |age| age < RetirementPlan::HealthCosts::MEDICARE_AGE }
    return if ages.empty? || !dollars?

    forty = MARKETPLACE[:benchmark].fetch(@plan.tax_state&.to_sym, MARKETPLACE[:average])
    factors = ages.map { |age| ageless? ? 1.0 : factor_at(age) / factor_at(40) }
    Price.new(monthly: (forty * factors.sum).round, growth_rate: ageless? ? BigDecimal("0") : growth_with_age(ages.max), people: ages.size)
  end

  # Part B and an average drug plan, for everyone.
  def medicare
    return if ages_today.empty? || !dollars?

    Price.new(monthly: ((MEDICARE[:part_b] + MEDICARE[:part_d]) * ages_today.size).round, growth_rate: BigDecimal("0"), people: ages_today.size)
  end

  private
    def dollars?
      @plan.user.family.currency == "USD"
    end

    def ageless?
      @plan.tax_state.in?(MARKETPLACE[:ageless])
    end

    def ages_today
      @ages_today ||= [ @plan.birth_year, *(@plan.partner_birth_year || @plan.birth_year if @plan.partner?) ].compact.map { |year| @as_of.year - year }
    end

    # The steady growth that gets from an age's price today to the one at 64.
    def growth_with_age(age)
      years = RetirementPlan::HealthCosts::MEDICARE_AGE - 1 - age
      return BigDecimal("0") unless years.positive?

      BigDecimal((factor_at(age + years) / factor_at(age))**(1.0 / years) - 1, 6).round(3)
    end

    def factor_at(age)
      @factors ||= MARKETPLACE[:ages].to_h { |from, factor| [ from.to_s.to_i, factor ] }
      @factors.select { |from, _| from <= age }.max&.last || 1.0
    end
end
