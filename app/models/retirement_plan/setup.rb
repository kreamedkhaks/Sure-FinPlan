# A new plan put together from a few answers: whether its user works, what
# comes in and goes out, and when they stop. Balances and the plan's rates come
# from what Sure already has; income never does.
#
# Only the year of birth has to be answered. Any other answer left blank falls
# back to an estimate, and one out of range is brought into it, so there is
# always a plan to show. Builds the plan without saving it.
class RetirementPlan::Setup
  include ActiveModel::Model
  include ActiveModel::Attributes

  STEPS = %w[people work taxes have income spending retirement].freeze
  WORK_STATUSES = %w[working retired break].freeze
  # The rates and assumptions a new plan takes from the user's current one, so
  # that comparing the two compares their choices.
  ASSUMPTIONS = %w[expected_annual_return inflation_rate safe_withdrawal_rate return_volatility success_target].freeze

  DEFAULT_RETIREMENT_AGE = 65
  PENSION_AGE = 65
  # What each answer may be; ages depend on the user's own, in #age_range.
  LIMITS = {
    tax_rate_percent: 0..50, salary: 0..100_000_000, contribution_percent: 0..100, match_percent: 0..25, bonus: 0..100_000_000,
    pension: 0..10_000_000, other_income: 0..10_000_000, social_security: 0..100_000, monthly_spending: 0..10_000_000
  }.freeze

  # Typical U.S. figures, used only for a family whose currency is the dollar.
  # Pay is the median for full-time work (Bureau of Labor Statistics, third
  # quarter of 2026) and spending the average for one person (its Consumer
  # Expenditure Survey, 2024), both rounded; the workplace plan rates are close
  # to the averages in Vanguard's How America Saves 2026.
  TYPICAL = { salary: 64_000, contribution_percent: 8, match_percent: 4, monthly_spending: 4_050 }.freeze
  TYPICAL_TAX_ON_PAY = 22
  TYPICAL_TAX_IN_RETIREMENT = 10
  # Social Security and Medicare, which pay owes and other income does not.
  PAYROLL_TAX_PERCENT = BigDecimal("7.65")

  attr_reader :user, :as_of

  attribute :birth_year, :integer
  attribute :work_status, :string, default: "working"
  LIMITS.each_key { |name| attribute name, :decimal }
  # Two letters, for the tax estimate only; the plan keeps the rate.
  attribute :state, :string
  attribute :back_to_work_age, :integer
  attribute :retirement_age, :integer
  attribute :end_age, :integer
  attribute :social_security_age, :integer

  # Which accounts fund the plan, as switches send them: "0" or "1" by id.
  attr_accessor :accounts

  validates :birth_year, numericality: { only_integer: true, greater_than_or_equal_to: 1900, less_than_or_equal_to: ->(setup) { setup.as_of.year } }
  validates :work_status, inclusion: { in: WORK_STATUSES }
  validates :state, inclusion: { in: ->(_) { RetirementPlan::IncomeTax.states.map(&:last) } }, allow_blank: true
  validate :plan_is_valid

  def initialize(user:, as_of:, **attributes)
    @user = user
    @as_of = as_of
    super(**attributes)
    assign_attributes(answered)
  end

  # What a new setup starts from: for a later plan, what the user's main one
  # says about their income.
  def self.start(user:, as_of:)
    new(user: user, as_of: as_of).tap { |setup| setup.assign_attributes(setup.send(:figures_of_base)) }
  end

  # The plan this one takes its assumptions, and what it does not ask, from:
  # the main one, unsaved when the user has none yet.
  def base
    @base ||= RetirementPlan.for(user)
  end

  def first_plan?
    base.new_record?
  end

  # The screens to go through. Who someone is, whether they work and what tax
  # they pay are the same in each of their plans, so those are asked once.
  def steps
    STEPS - [ *("people" if base.birth_year), *(%w[work taxes] if base.own_income?) ]
  end

  def age
    as_of.year - birth_year if birth_year
  end

  def works?
    work_status != "retired"
  end

  def on_break?
    work_status == "break"
  end

  # The answer, or what stands in for it.
  def figure(name)
    (public_send(name) || estimate(name) || 0).clamp(LIMITS.fetch(name))
  end

  # What a blank answer counts as; nil when there is nothing to go by.
  def estimate(name)
    case name
    when :tax_rate_percent then works? ? tax_on_pay : TYPICAL_TAX_IN_RETIREMENT
    when :monthly_spending then usual_spending || typical(name)
    when :social_security then social_security_estimate
    else typical(name)
    end
  end

  # An age the user chose, or the usual one, within what makes sense for them.
  def age_figure(name)
    usual = {
      back_to_work_age: (age || 0) + 1, retirement_age: DEFAULT_RETIREMENT_AGE, end_age: base.end_age,
      social_security_age: RetirementPlan::SocialSecurity::FULL_AGE
    }.fetch(name)

    (public_send(name) || usual).clamp(age_range(name))
  end

  def age_range(name)
    now = age || 0
    case name
    when :end_age then (now + 1).clamp(50, 120)..120
    when :social_security_age then RetirementPlan::SocialSecurity::CLAIM_AGES
    else [ now, age_figure(:end_age) ].min..age_figure(:end_age)
    end
  end

  # Whether there are tax tables to go by.
  def in_dollars?
    user.family.currency == "USD"
  end

  def account_groups
    RetirementPlan::AccountRoles.new(plan, balance_sheet: user.family.balance_sheet(user: user), as_of: as_of).groups
  end

  def loans
    @loans ||= base.loan_lines(as_of: as_of)
  end

  # What the plan's income and spending come to this year.
  def projection
    plan.projection(as_of: as_of)
  end

  def plan
    @plan ||= build_plan
  end

  def save
    base.convert_assets(as_of: as_of)
    return false if invalid?

    RetirementPlan.transaction do
      base.update!(birth_year: birth_year) if base.persisted? && base.birth_year.nil?
      plan.save!
    end
    true
  rescue ActiveRecord::RecordNotUnique
    errors.add(:base, :taken)
    false
  end

  private
    # What the user has already said, which a form cannot change.
    def answered
      { birth_year: base.birth_year, **(base.own_income? ? work_in_base : {}) }.compact
    end

    def work_in_base
      return { work_status: "retired", tax_rate_percent: base_lines.find(&:income?)&.tax_rate_percent } unless base_salary

      starts = base_salary.start_year
      away = starts && base.birth_year && starts > as_of.year
      { work_status: away ? "break" : "working", back_to_work_age: (starts - base.birth_year if away), tax_rate_percent: base_salary.tax_rate_percent }
    end

    def figures_of_base
      return {} unless base.own_income?

      bonus, pension, benefit = %w[bonus pension social_security].map { |type| base_lines.find { |line| line.income_type == type } }
      {
        salary: base_salary&.annual_amount, contribution_percent: base_salary&.contribution_rate_percent, match_percent: base_salary && base_salary.employer_rate * 100,
        bonus: bonus&.annual_amount, pension: monthly(pension), social_security: (monthly(benefit) unless works?),
        retirement_age: (base.retirement_date.year - base.birth_year if base.retirement_date && base.birth_year),
        social_security_age: (benefit.start_year - base.birth_year if benefit&.start_year && base.birth_year)
      }.compact
    end

    # The user's own lines, in the currency the setup asks in.
    def base_lines
      @base_lines ||= base.persisted? ? base.streams.order(:created_at).select { |line| line.currency == user.family.currency && line.earner != "partner" } : []
    end

    def base_salary
      base_lines.find(&:salary?)
    end

    def monthly(line)
      line && line.annual_amount / 12
    end

    def typical(name)
      TYPICAL[name] if in_dollars?
    end

    def tax_on_pay
      return TYPICAL_TAX_ON_PAY unless in_dollars? && figure(:salary).positive?

      salary = figure(:salary)
      untaxed = salary * figure(:contribution_percent) / 100
      RetirementPlan::IncomeTax.new(pay: salary + figure(:bonus), untaxed: untaxed, state: state).percent.clamp(LIMITS[:tax_rate_percent])
    end

    def social_security_estimate
      return unless in_dollars?
      return RetirementPlan::SocialSecurity::AVERAGE_BENEFIT unless works?

      RetirementPlan::SocialSecurity.full_benefit(figure(:salary)).round
    end

    def usual_spending
      return @usual_spending if defined?(@usual_spending)

      monthly = (base.living_costs_to_start_from(as_of: as_of) / 12).round
      @usual_spending = (monthly if monthly.positive?)
    end

    def build_plan
      plan = RetirementPlan.new(
        user: user, name: (free_name unless first_plan?), main: first_plan?, own_income: true, streams_seeded_on: as_of, birth_year: birth_year,
        **base.attributes.slice(*ASSUMPTIONS), end_age: age_figure(:end_age), retirement_date: retirement_date
      )
      funding_ids.each { |id| plan.funding_links.build(account_id: id) }
      [ *income_lines, spending_line, *loans ].compact.each { |line| plan.streams.build(**line, valued_on: as_of) }
      plan.streams.each(&:valid?)
      plan
    end

    def free_name
      taken = user.retirement_plans.pluck(:name)
      (2..).lazy.map { |number| I18n.t("planning.setups.plan_name", number: number) }.find { |name| taken.exclude?(name) }
    end

    # None when every account is in, so that the plan takes in later ones too.
    # The same goes with every switch off: a plan has to draw on something.
    def funding_ids
      eligible = base.eligible_funding_accounts.pluck(:id)
      chosen = accounts ? eligible.reject { |id| accounts[id].to_s == "0" } : base.funding_account_ids
      (eligible - chosen).empty? ? [] : chosen
    end

    # 1 January of the year the user reaches the age, or of this one when they
    # have stopped already.
    def retirement_date
      return if birth_year.nil?

      Date.new(works? ? birth_year + age_figure(:retirement_age) : as_of.year, 1, 1)
    end

    def income_lines
      return [] if birth_year.nil?

      [ *(pay_lines if works?), pension_line, line("other", figure(:other_income), monthly: true), benefit_line ].compact
    end

    def pay_lines
      span = { end_at_retirement: true }
      if on_break?
        # Nothing to go back to once retired.
        return [] if age_figure(:back_to_work_age) >= age_figure(:retirement_age)

        span[:start_year] = birth_year + age_figure(:back_to_work_age)
      end
      tax = figure(:tax_rate_percent)

      [ line("salary", figure(:salary), tax: tax, **span, **workplace_plan), line("bonus", figure(:bonus), tax: tax, **span) ]
    end

    # The employer's part as a match in full, up to its share of pay. More than
    # the user puts in is a match of over 100% on all of that.
    def workplace_plan
      own, employer = figure(:contribution_percent), figure(:match_percent)
      return {} if own.zero?

      if employer <= own
        { contribution_rate_percent: own, match_rate_percent: 100, match_up_to_percent: employer }
      else
        { contribution_rate_percent: own, match_rate_percent: [ employer / own * 100, 999 ].min.to_d.round(2), match_up_to_percent: own }
      end
    end

    def pension_line
      line("pension", figure(:pension), monthly: true, start_year: (from_age(PENSION_AGE) if works?))
    end

    # For someone at work the benefit depends on when they claim it. Someone who
    # has stopped was asked what they get.
    def benefit_line
      claim_age = age_figure(:social_security_age)
      amount = works? ? estimate(:social_security).to_d * RetirementPlan::SocialSecurity.share_at(claim_age) : figure(:social_security)

      line("social_security", amount.round(2), monthly: true, start_year: from_age(claim_age))
    end

    def from_age(age)
      [ birth_year + age, as_of.year ].max
    end

    # The tax rate asked for is on pay. Other income owes no payroll tax.
    def tax_on_other_income
      works? ? [ figure(:tax_rate_percent) - PAYROLL_TAX_PERCENT, 0 ].max : figure(:tax_rate_percent)
    end

    def line(type, amount, monthly: false, tax: tax_on_other_income, **rest)
      return unless amount.positive?

      { kind: "income", income_type: type, earner: "you", name: I18n.t("retirement_plans.income_types.#{type}"), indexed: true,
        amount: amount.to_s, amount_period: monthly ? "month" : "year", tax_rate_percent: tax, **rest }
    end

    def spending_line
      amount = figure(:monthly_spending)
      return unless amount.positive?

      { kind: "expense", name: I18n.t("retirement_plans.streams.seeded.living_costs"), amount: amount.to_s, amount_period: "month" }
    end

    def plan_is_valid
      return if errors.any? || plan.valid?

      problems = plan.errors.reject { |error| error.attribute == :streams }.map(&:full_message) + plan.streams.flat_map { |line| line.errors.full_messages }
      errors.add(:base, :invalid_plan, problems: problems.uniq.to_sentence)
    end
end
