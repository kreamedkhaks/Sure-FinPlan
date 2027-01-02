# What a setup asks about one of the people a plan is for: when they were born,
# whether they work, what they earn and when they stop. Anything blank falls
# back to an estimate, and anything out of range is brought into it.
class RetirementPlan::Setup::Person
  include ActiveModel::Model
  include ActiveModel::Attributes

  WORK_STATUSES = %w[working retired break].freeze
  DEFAULT_RETIREMENT_AGE = 65
  DEFAULT_END_AGE = 90
  PENSION_AGE = 65
  # What each answer may be; ages depend on the person's own, in #age_range.
  LIMITS = {
    salary: 0..100_000_000, contribution_percent: 0..100, match_percent: 0..25, bonus: 0..100_000_000,
    pension: 0..10_000_000, other_income: 0..10_000_000, social_security: 0..100_000
  }.freeze
  AGES = %i[back_to_work_age retirement_age end_age social_security_age].freeze

  # Typical U.S. figures, used only for a family whose currency is the dollar.
  # Pay is the median for full-time work (Bureau of Labor Statistics, third
  # quarter of 2026), rounded; the workplace plan rates are close to the
  # averages in Vanguard's How America Saves 2026.
  TYPICAL = {
    salary: 64_000, contribution_percent: 8, match_percent: 4, social_security: RetirementPlan::SocialSecurity::AVERAGE_BENEFIT
  }.freeze

  # "you" or "partner", as RetirementPlan::Stream::EARNERS has them.
  attr_reader :earner, :setup

  attribute :bonus_kind, :string, default: "percent"
  attribute :include_bonus, :boolean, default: true
  attribute :name, :string
  attribute :birth_year, :integer
  attribute :birth_month, :integer
  # Blank until they say, which counts as working.
  attribute :work_status, :string
  LIMITS.each_key { |name| attribute name, :decimal }
  AGES.each { |name| attribute name, :integer }

  delegate :as_of, to: :setup

  validates :birth_year, numericality: { only_integer: true, greater_than_or_equal_to: 1900, less_than_or_equal_to: ->(person) { person.as_of.year } }
  validates :birth_month, numericality: { only_integer: true, in: 1..12 }, allow_nil: true
  validates :bonus_kind, inclusion: { in: %w[percent amount] }
  validates :bonus, numericality: { in: 0..1000 }, if: -> { works? && bonus_kind == "percent" }, allow_nil: true
  validates :work_status, inclusion: { in: WORK_STATUSES }, allow_blank: true

  def initialize(earner, setup:, **attributes)
    @earner = earner
    @setup = setup
    super(**attributes)
  end

  def partner?
    earner == "partner"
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
    TYPICAL[name] if setup.in_dollars?
  end

  # An age they chose, or the usual one, within what makes sense for them.
  def age_figure(name)
    (public_send(name) || usual_age(name)).clamp(age_range(name))
  end

  # Next year at the earliest, for what is still ahead of them.
  def usual_age(name)
    next_age = (age || 0) + 1
    case name
    when :back_to_work_age then next_age
    when :retirement_age then [ DEFAULT_RETIREMENT_AGE, next_age ].max
    when :end_age then partner? ? DEFAULT_END_AGE : setup.base.end_age
    when :social_security_age then RetirementPlan::SocialSecurity::FULL_AGE
    end
  end

  def age_range(name)
    now = age || 0
    case name
    when :end_age then (now + 1).clamp(50, 120)..120
    when :social_security_age then RetirementPlan::SocialSecurity::CLAIM_AGES
    else [ now, age_figure(:end_age) ].min..age_figure(:end_age)
    end
  end

  def end_year
    birth_year + age_figure(:end_age)
  end

  # The year they no longer work in; this one when they have stopped already.
  def stop_year
    works? ? birth_year + age_figure(:retirement_age) : as_of.year
  end

  # They stop in the month they reach the age, or in January without a month of
  # birth. Someone who has stopped already did so before the year began.
  def stop_date
    Date.new(stop_year, (birth_month if works?) || 1, 1)
  end

  # The full benefit at the full age, from today's salary. Nil outside the U.S.
  def benefit_from_pay
    RetirementPlan::SocialSecurity.full_benefit(figure(:salary)).round if setup.in_dollars?
  end

  def pay
    return 0 unless works?

    salary = figure(:salary)
    salary + (bonus_kind == "percent" ? salary * figure(:bonus) / 100 : figure(:bonus))
  end

  # The part of it that goes into a workplace plan before tax.
  def untaxed_pay
    return 0 unless works? && figure(:salary).positive?

    (include_bonus ? pay : figure(:salary)) * figure(:contribution_percent) / 100
  end

  # What the tax estimate is on: pay, or a retired household's other income.
  def taxed_income
    return RetirementPlan::Taxes::Person.new(pay: pay, untaxed_pay: untaxed_pay) if setup.anyone_works?

    RetirementPlan::Taxes::Person.new(pension: figure(:pension) * 12, other: figure(:other_income) * 12, social_security: figure(:social_security) * 12)
  end

  # Attributes for the plan's streams. What someone gets ends with them when
  # the plan runs on for somebody else.
  def income_lines
    return [] if birth_year.nil?

    lines = [ *(pay_lines if works?), pension_line, line("other", figure(:other_income), monthly: true), benefit_line ].compact
    lines.each { |line| line[:end_year] ||= end_year if line[:end_anchor].nil? && end_year < setup.last_year }
  end

  private
    def pay_lines
      # The plan's retirement is its user's own; a partner's is a month here,
      # and a milestone once the plan is saved.
      span = partner? ? { end_year: stop_date.prev_day.year, end_month: stop_date.prev_day.month } : { end_anchor: RetirementPlan::Timeline::RETIREMENT }
      return [] if stop_date <= as_of

      if on_break?
        # Nothing to go back to once retired.
        return [] if age_figure(:back_to_work_age) >= age_figure(:retirement_age)

        span.merge!(from_age(age_figure(:back_to_work_age)))
      end
      tax = setup.figure(:tax_rate_percent)

      return [ line("bonus", pay, tax: tax, **span) ] if figure(:salary).zero?

      [ line("salary", figure(:salary), bonus: figure(:bonus), bonus_kind:, include_bonus:, tax: tax, **span, **workplace_plan) ]
    end

    # An employer that matches adds nothing for someone who puts in nothing.
    def workplace_plan
      own, employer = figure(:contribution_percent), figure(:match_percent)
      return {} if own.zero?

      { contribution_rate_percent: own, employer_rate_percent: employer }
    end

    def pension_line
      line("pension", figure(:pension), monthly: true, **(works? ? from_age(PENSION_AGE) : {}))
    end

    # For someone at work the benefit depends on when they claim it. Someone who
    # has stopped was asked what they get.
    def benefit_line
      claim_age = age_figure(:social_security_age)
      amount = works? ? benefit_from_pay.to_d * RetirementPlan::SocialSecurity.share_at(claim_age) : figure(:social_security)

      line("social_security", amount.round(2), monthly: true, **from_age(claim_age))
    end

    # From the month they reach an age, or from this year once they have.
    def from_age(age)
      reached = Date.new(birth_year + age, birth_month || 1, 1)
      reached > as_of ? { start_year: reached.year, start_month: (reached.month if birth_month) }.compact : { start_year: as_of.year }
    end

    def line(type, amount, monthly: false, tax: setup.tax_on_other_income, **rest)
      return unless amount.positive?
      return if rest[:start_year] && rest[:start_year] > end_year

      { kind: "income", income_type: type, earner: earner, name: line_name(type), indexed: true,
        amount: amount.to_s, amount_period: monthly ? "month" : "year", tax_rate_percent: tax, **rest }
    end

    def line_name(type)
      type = I18n.t("retirement_plans.income_types.#{type}")
      partner? ? I18n.t("planning.setups.partner_line", type: type, name: name.presence || I18n.t("planning.setups.partner")) : type
    end
end
