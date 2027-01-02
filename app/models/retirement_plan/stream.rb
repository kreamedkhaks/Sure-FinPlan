# Something a retirement plan spends or receives over a span of time.
# The simulation reads these as RetirementPlan::Simulation::Stream.
#
# expense: recurring spending, drawn from the portfolio once retired.
# income:  a pension or similar, set against that spending once retired.
# one_off: a single amount out of the portfolio in its start year, or one
#          that comes round every so many years, such as a new car.
# one_off_income: the same coming in, such as an inheritance.
#
# Each end is a year, and a month of it: blank is January at the start and
# December at the end. A one-off is paid as its month starts. Or it is tied to a milestone or retirement: it starts "from"
# or "after" it, ends "until" it or "through" it, moved by an offset in years.
class RetirementPlan::Stream < ApplicationRecord
  include RetirementPlan::Anchored

  # A null share on a pre-existing expense keeps the plan's withdrawal rule.
  attribute :flexible_percent, :integer, default: 0
  attr_writer :flexibility
  FLEXIBILITY = %w[essential partial discretionary].freeze

  KINDS = %w[expense income one_off one_off_income].freeze
  ONE_OFF_KINDS = %w[one_off one_off_income].freeze
  # How often an amount comes round, and how many times that is a year.
  PERIODS_PER_YEAR = { "year" => 1, "quarter" => 4, "month" => 12, "twice_month" => 24, "two_weeks" => 26, "week" => 52 }.freeze
  AMOUNT_PERIODS = PERIODS_PER_YEAR.keys.freeze
  # The same as one choice, with a one-off and one that comes round.
  FREQUENCIES = [ *AMOUNT_PERIODS, "once", "repeats" ].freeze
  # What recurring income is, and whose. Work stops at retirement and benefits
  # start there unless the user says otherwise.
  WORK_TYPES = %w[salary bonus side_work].freeze
  BENEFIT_TYPES = %w[pension social_security].freeze
  INCOME_TYPES = [ *WORK_TYPES, *BENEFIT_TYPES, "other" ].freeze
  EARNERS = %w[you partner].freeze
  # Either side of inflation. Mirrors the database check.
  GROWTH_LIMIT = BigDecimal("0.2")
  START_EDGES = %w[from after].freeze
  END_EDGES = %w[until through].freeze
  OFFSET_LIMIT = 30
  SOURCES = %w[seeded_living_costs seeded_loan seeded_home manual].freeze

  belongs_to :retirement_plan
  # The loan a seeded repayment came from, or the property `home_cost` is a
  # cost of. Kept when the account goes: the
  # user may have edited the stream since.
  belongs_to :account, optional: true
  # What goes from pay into retirement accounts.
  has_many :contributions, -> { order(:position, :created_at) }, class_name: "RetirementPlan::Contribution", inverse_of: :stream, dependent: :destroy
  accepts_nested_attributes_for :contributions, allow_destroy: true

  anchors :start, milestone: :start_milestone, retirement: :start_at_retirement
  anchors :end, milestone: :end_milestone, retirement: :end_at_retirement
  anchors :part_time_from, milestone: :part_time_from_milestone, retirement: :part_time_from_at_retirement
  anchors :part_time_to, milestone: :part_time_to_milestone, retirement: :part_time_to_at_retirement

  before_validation :default_currency, on: :create
  before_validation :follow_frequency, if: -> { @frequency }
  before_validation :follow_preset, if: :will_save_change_to_preset?
  before_validation :drop_settings_of_other_kinds
  before_validation :apply_flexibility
  before_validation :annualize_amount, if: -> { @entered_amount }
  before_validation :leave_home_value, if: -> { home_rate && !will_save_change_to_home_rate? }
  before_validation :value_amount_today, if: -> { will_save_change_to_annual_amount? || will_save_change_to_indexed? || one_off_paid_now? }
  before_validation :date_one_off, if: :one_off_paid_now?
  after_save { @entered_amount = @frequency = @flexibility = nil }

  validates :flexibility, inclusion: { in: [ *FLEXIBILITY, "plan" ] }, if: :classifiable?
  validates :flexible_percent, numericality: { only_integer: true, in: 1..99 }, if: -> { classifiable? && flexibility == "partial" }
  validates :name, presence: true
  validates :currency, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :source, inclusion: { in: SOURCES }
  validates :preset, inclusion: { in: RetirementPlan::Preset::KEYS }, allow_nil: true
  validates :every_years, presence: true, if: -> { @frequency == "repeats" }
  validates :home_cost, inclusion: { in: RetirementPlan::HomeCosts::KINDS }, allow_nil: true
  validates :home_rate, numericality: { greater_than: 0, less_than_or_equal_to: 1 }, allow_nil: true
  validates :bonus_kind, inclusion: { in: %w[percent amount] }
  validates :bonus, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: ->(line) { line.bonus_kind == "percent" ? 1000 : 100_000_000 } }
  validates :annual_amount, numericality: { greater_than: 0 }
  validates :start_year, :end_year, numericality: { only_integer: true }, allow_nil: true
  validates :start_month, :end_month, :part_time_from_month, :part_time_to_month, numericality: { only_integer: true, in: 1..12 }, allow_nil: true
  validates :valued_on, presence: true
  validates :amount_period, inclusion: { in: AMOUNT_PERIODS }
  validates :growth_rate, numericality: { greater_than_or_equal_to: -GROWTH_LIMIT, less_than_or_equal_to: GROWTH_LIMIT }
  validates :every_years, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 100 }, allow_nil: true
  validate :growth_input_is_a_number
  validates :income_type, inclusion: { in: INCOME_TYPES }, if: :income?
  validates :earner, inclusion: { in: EARNERS }, if: :income?
  validate :contributions_fit_in_pay
  validates :tax_rate, numericality: { greater_than_or_equal_to: 0, less_than: 1 }
  with_options if: :part_time? do
    validates :part_time_share, numericality: { greater_than_or_equal_to: 0, less_than: 1 }
    validates :part_time_from, numericality: { only_integer: true }, unless: :part_time_from_anchor
    validates :part_time_to, numericality: { only_integer: true, greater_than_or_equal_to: ->(stream) { stream.part_time_from || 0 } }, unless: :part_time_to_anchor
    validate :part_time_ends_no_earlier_than_it_starts
  end
  validate :percent_inputs_are_numbers
  validates :start_edge, inclusion: { in: START_EDGES }
  validates :end_edge, inclusion: { in: END_EDGES }
  validates :start_offset_years, :end_offset_years, numericality: { only_integer: true, in: -OFFSET_LIMIT..OFFSET_LIMIT }
  validate :milestones_can_place_it
  validate :ends_no_earlier_than_it_starts
  # Only when the account changes: a form resubmits the account a stream
  # already holds, and a loan that has since stopped being shared must not
  # block an edit of its seeded repayment.
  validate :account_is_in_the_users_finances, if: :will_save_change_to_account_id?

  def one_off?
    kind.in?(ONE_OFF_KINDS)
  end

  def income?
    kind == "income"
  end

  def salary?
    income? && income_type == "salary"
  end

  def taxed?
    kind.in?(%w[income one_off_income])
  end

  # Pay from work, which can go into a workplace retirement plan.
  def work?
    income? && income_type.in?(WORK_TYPES)
  end

  # Those it will have once it is saved.
  def kept_contributions
    contributions.reject(&:marked_for_destruction?)
  end

  # Of its pay, what they put into retirement accounts and what the employer
  # adds, before any limit.
  def contribution_rate
    kept_contributions.sum(BigDecimal("0"), &:own_rate)
  end

  def employer_rate
    kept_contributions.sum(BigDecimal("0"), &:employer_rate)
  end

  # The same in percent, to change on an income with one contribution at most.
  { contribution_rate: :own_rate, employer_rate: :employer_rate }.each do |total, rate|
    define_method(:"#{total}_percent") do
      kept_contributions.one? ? kept_contributions.first.public_send(:"#{rate}_percent") : public_send(total) * 100
    end

    define_method(:"#{total}_percent=") do |percent|
      raise ArgumentError, "an income with several contributions has no one #{total}" if kept_contributions.many?
      next if kept_contributions.empty? && percent.to_s.strip.in?([ "", "0" ])

      (kept_contributions.first || contributions.build).public_send(:"#{rate}_percent=", percent)
    end
  end

  def annual_bonus
    return 0 unless salary? && bonus.to_d.positive?

    bonus_kind == "percent" ? annual_amount.to_d * bonus / 100 : bonus
  end

  # Contributions are expressed as shares of the simulated income, including
  # any bonus even when the workplace plan only covers base salary.
  def eligible_share
    return 1 if include_bonus? || annual_bonus.zero?

    annual_amount / (annual_amount + annual_bonus)
  end

  def simulated_employer_rate
    employer_rate * eligible_share
  end

  # The part of it that goes in before tax.
  def pretax_rate
    kept_contributions.select(&:pretax?).sum(BigDecimal("0"), &:own_rate) * eligible_share
  end

  # What each unit of the amount comes to in a year: what is left of it after
  # tax, what was put into a workplace plan before tax, and the employer's
  # part, which comes on top.
  def kept_share
    (1 - pretax_rate) * (1 - tax_rate) + pretax_rate + simulated_employer_rate
  end

  # What the simulation counts of each unit of the amount: with brackets, all of
  # it and the employer's part, as they take the tax out.
  def simulated_share
    taxed_by_bracket? ? 1 + simulated_employer_rate : kept_share
  end

  # Whether its tax comes from the plan's brackets rather than a rate of its own.
  # A one-off keeps its rate, as an inheritance is taxed unlike anything earned.
  def taxed_by_bracket?
    income? && !own_tax_rate && !!retirement_plan&.bracket_taxes?
  end

  # The rate typed for this income: none while the plan's brackets decide.
  # Entering one makes it the income's own, and clearing it gives it back.
  def chosen_tax_rate_percent
    tax_rate_percent unless taxed_by_bracket?
  end

  def chosen_tax_rate_percent=(percent)
    self.own_tax_rate = percent.present?
    self.tax_rate_percent = percent.presence || (0 if retirement_plan&.bracket_taxes?)
  end

  # Whether any part of a part-time stretch is filled in.
  def part_time?
    [ part_time_share, part_time_from, part_time_to, part_time_from_anchor, part_time_to_anchor ].any?
  end

  # The span its type usually has: work until retirement, a benefit from it.
  def default_span
    self.end_anchor = RetirementPlan::Timeline::RETIREMENT if income_type.in?(WORK_TYPES)
    self.start_anchor = RetirementPlan::Timeline::RETIREMENT if income_type.in?(BENEFIT_TYPES)
  end

  # As RetirementPlan::Simulation::Stream reads them; nil for a plain year.
  def start_link
    [ start_anchor, start_edge, start_offset_years ] if start_anchor
  end

  def end_link
    [ end_anchor, end_edge, end_offset_years ] if end_anchor
  end

  def classifiable?
    kind == "expense" && !repayment?
  end

  def flexibility_options
    flexible_percent.nil? && persisted? && kind == "expense" ? [ "plan", *FLEXIBILITY ] : FLEXIBILITY
  end

  def flexibility
    return @flexibility if @flexibility

    case flexible_percent
    when nil then "plan"
    when 0 then "essential"
    when 100 then "discretionary"
    else "partial"
    end
  end

  # A loan's repayments, unless the user made the line something else.
  def repayment?
    source == "seeded_loan" && kind == "expense"
  end

  # What health insurance it is, whose price goes by the household's income: nil,
  # :marketplace or :medicare.
  def coverage
    return unless kind == "expense"

    key = RetirementPlan::Preset.for(self).key
    key.to_sym if key.in?(%w[marketplace medicare])
  end

  # Whether it is a share of what a property is worth, and so changes with it.
  def follows_home?
    home_rate.present? && account.present? && kind == "expense" && indexed && account.currency == currency && account.balance.positive?
  end

  # A year of it: its share of what the home is worth now, or the amount it has.
  def current_annual_amount
    follows_home? ? account.balance * home_rate : annual_amount
  end

  # The amount as entered: one payment of a line paid several times a year,
  # otherwise #annual_amount. Written with its period, in either order; the yearly
  # figure is worked out on validation.
  def amount
    return @entered_amount if @entered_amount

    current = annual_amount && current_annual_amount / PERIODS_PER_YEAR.fetch(amount_period, 1)
    follows_home? ? current.round(2) : current
  end

  def amount=(amount)
    @entered_amount = amount.to_s
  end

  # How often it is paid: one of its periods, "once", or "repeats" every so many
  # years. Decides the kind on validation, on the side of the plan the line is on.
  def frequency
    return @frequency if @frequency

    one_off? ? (every_years ? "repeats" : "once") : amount_period
  end

  def frequency=(frequency)
    @frequency = frequency.presence_in(FREQUENCIES)
  end

  # Growth on top of inflation, in percent; blank is none.
  def growth_rate_percent
    @growth_input || growth_rate && growth_rate * 100
  end

  def growth_rate_percent=(percent)
    parsed = percent.blank? ? BigDecimal("0") : BigDecimal(percent.to_s.strip, exception: false)
    @growth_input = parsed ? nil : percent
    self.growth_rate = parsed / 100 if parsed
  end

  # Shares entered in percent. A blank tax rate is refused for pay from work:
  # it is entered before tax, so leaving the tax out has to be a choice.
  %i[tax_rate part_time_share].each do |attribute|
    define_method(:"#{attribute}_percent") do
      percent_inputs.fetch(attribute) { public_send(attribute)&.*(100) }
    end

    define_method(:"#{attribute}_percent=") do |percent|
      parsed = BigDecimal(percent.to_s.strip, exception: false)
      parsed ? percent_inputs.delete(attribute) : percent_inputs[attribute] = percent.presence
      public_send(:"#{attribute}=", parsed ? parsed / 100 : (0 unless attribute == :part_time_share))
    end
  end

  # The amount in `currency` at the rate on `date`, after tax and with
  # what goes into a workplace plan; before tax when the plan's brackets are to
  # tax it. Raises
  # Money::ConversionError when there is no rate. A seeded stream is today's
  # spending, which the contribution already nets before retirement; one the
  # user has given another type counts as their own line until it is an
  # expense again.
  def to_simulation_stream(currency:, date:)
    amount = Money.new(current_annual_amount + annual_bonus, self.currency).exchange_to(currency, date: date).amount
    kept = simulated_share
    treatment = RetirementPlan::Taxes::Treatment.for(self) if taxed_by_bracket?
    RetirementPlan::Simulation::Stream.new(id:, kind:, annual_amount: amount * kept, flexible_percent:, treatment:, start_year:, end_year:, start_month:, end_month:, indexed:, coverage:,
                                           valued_on: follows_home? ? date : valued_on, seeded: source != "manual" && kind == "expense", growth_rate: simulated_growth_rate, every_years:,
                                           repayment: repayment?, start_link:, end_link:, contributions: simulated_contributions(kept, currency: currency, date: date),
                                           part_time: (simulated_part_time if part_time?))
  end

  private
    def simulated_contributions(whole, currency:, date:)
      kept_contributions.map do |contribution|
        limit = Money.new(contribution.yearly_limit, self.currency).exchange_to(currency, date: date).amount if contribution.limit_kind == "custom" && contribution.yearly_limit
        contribution.to_simulation(whole: whole / eligible_share, relief_rate: taxed_by_bracket? ? 0 : tax_rate, limit: limit)
      end
    end

    def simulated_part_time
      RetirementPlan::Savings::PartTime.new(share: part_time_share, from: part_time_from, to: part_time_to, from_month: part_time_from_month, to_month: part_time_to_month,
                                            from_link: ([ part_time_from_anchor, "from", 0 ] if part_time_from_anchor), to_link: ([ part_time_to_anchor, "until", 0 ] if part_time_to_anchor))
    end

    def follow_frequency
      one_off = @frequency.in?(%w[once repeats])
      self.kind = if taxed? then one_off ? "one_off_income" : "income"
      else one_off ? "one_off" : "expense"
      end
      self.amount_period = @frequency unless one_off
      self.every_years = nil unless @frequency == "repeats"
    end

    def apply_flexibility
      unless classifiable?
        @flexibility = nil
        self.flexible_percent = nil
        return
      end

      case flexibility
      when "essential" then self.flexible_percent = 0
      when "discretionary" then self.flexible_percent = 100
      when "plan" then self.flexible_percent = nil
      end
    end

    # What it is says what type of income it is.
    def follow_preset
      type = RetirementPlan::Preset.find(preset)&.income_type
      self.income_type = type if type
    end

    def simulated_growth_rate
      follows_home? && retirement_plan ? growth_rate + retirement_plan.home_growth_over_inflation(account_id) : growth_rate
    end

    # Another amount entered for a share of a home's value takes its place, and
    # so does being anything but an expense that keeps up with prices. The form
    # sends the amount it showed back, to the cent.
    def leave_home_value
      shown_again = (annual_amount.to_d - current_annual_amount).abs <= BigDecimal("0.01") * PERIODS_PER_YEAR.fetch(amount_period, 1)
      self.home_rate = nil if kind != "expense" || !indexed || (will_save_change_to_annual_amount? && !shown_again)
    end

    # The family's currency when the stream is entered, the same default a
    # Goal or Budget takes.
    def default_currency
      self.currency ||= retirement_plan&.user&.family&.currency
    end

    # An amount is entered in the money of the day it is entered or changed
    # on, so a new or changed amount is valued today unless the caller names
    # the date, as seeding does. So is one newly marked indexed: until then it
    # was a fixed nominal figure, and a one-off newly left without a year,
    # which is paid now. Any other edit keeps the date.
    def value_amount_today
      self.valued_on = Date.current unless will_save_change_to_valued_on?
    end

    # A one-off entered without a year, or left without one by an edit, is
    # paid in the year it is valued in: the day of that save, or the date the
    # caller names. The year is stored, so the one-off stays in it. A new
    # stream always sets its kind, so creating one counts as the kind changing.
    def one_off_paid_now?
      one_off? && start_year.nil? && start_anchor.nil? && (will_save_change_to_start_year? || will_save_change_to_kind?)
    end

    def date_one_off
      self.start_year = valued_on&.year
    end

    # A one-off is one amount, not one a month, and keeps a To year only while
    # it repeats. A yearly line has no gap between years, and a fixed amount
    # does not grow.
    def drop_settings_of_other_kinds
      if income?
        self.income_type ||= "other"
        self.earner ||= "you"
      else
        self.income_type = self.earner = nil
        self.part_time_share = self.part_time_from = self.part_time_to = self.part_time_from_anchor = self.part_time_to_anchor = nil
        percent_inputs.delete(:part_time_share)
      end
      unless taxed?
        self.tax_rate = 0
        self.own_tax_rate = false
        percent_inputs.delete(:tax_rate)
      end
      self.tax_rate ||= 0
      self.bonus = 0 if bonus_before_type_cast.blank?
      unless salary?
        self.bonus = 0
        self.bonus_kind = "percent"
        self.include_bonus = true
      end
      contributions.each(&:mark_for_destruction) unless work?
      kept_contributions.each_with_index { |contribution, index| contribution.position = index }

      if one_off?
        self.amount_period = "year"
        self.end_year = self.end_anchor = nil if every_years.nil?
      else
        self.every_years = nil
      end
      self.growth_rate = 0 unless indexed

      self.start_year = nil if start_anchor
      self.end_year = nil if end_anchor
      self.part_time_from = nil if part_time_from_anchor
      self.part_time_to = nil if part_time_to_anchor
      # A month is of a year. A one-off without one is paid in its first.
      self.start_month = nil if start_year.nil?
      self.end_month = nil if end_year.nil?
      self.part_time_from_month = nil if part_time_from.nil?
      self.part_time_to_month = nil if part_time_to.nil?
      self.start_offset_years ||= 0
      self.end_offset_years ||= 0
    end

    # Only the plan's own milestones, and no years ahead of one that waits on
    # money, which nobody knows until it comes.
    def milestones_can_place_it
      { start: start_milestone_id, end: end_milestone_id, part_time_from: part_time_from_milestone_id, part_time_to: part_time_to_milestone_id }.each do |side, id|
        next if id.nil?

        if !retirement_plan&.custom_milestones&.exists?(id: id)
          errors.add(:"#{side}_milestone", :invalid)
        elsif side.in?(%i[start end]) && public_send(:"#{side}_offset_years").to_i.negative? && !retirement_plan.dated_milestone?(id)
          errors.add(:"#{side}_offset_years", :before_an_amount)
        end
      end
    end

    # Text that is no number goes on as it is, for the validation to refuse.
    def annualize_amount
      entered = BigDecimal(@entered_amount.strip, exception: false)
      self.annual_amount = entered ? entered * PERIODS_PER_YEAR.fetch(amount_period, 1) : @entered_amount
    end

    # What was typed for a share, when it is no number: nil for a blank.
    def percent_inputs
      @percent_inputs ||= {}
    end

    def percent_inputs_are_numbers
      percent_inputs.each do |attribute, entered|
        if entered
          errors.add(:"#{attribute}_percent", :not_a_number)
        elsif attribute == :tax_rate && income_type.in?(WORK_TYPES)
          errors.add(:tax_rate_percent, :blank)
        end
      end
    end

    def contributions_fit_in_pay
      errors.add(:contributions, :over_pay) if kept_contributions.many? && contribution_rate > 1
    end

    def growth_input_is_a_number
      errors.add(:growth_rate, :not_a_number) if @growth_input && indexed
    end

    def ends_no_earlier_than_it_starts
      return if start_year.blank? || end_year.blank?

      if end_year < start_year
        errors.add(:end_year, :greater_than_or_equal_to, count: start_year)
      elsif end_year == start_year && (end_month || 12) < (start_month || 1)
        errors.add(:end_month, :before_start)
      end
    end

    def part_time_ends_no_earlier_than_it_starts
      return unless part_time_from.present? && part_time_from == part_time_to

      errors.add(:part_time_to_month, :before_start) if (part_time_to_month || 12) < (part_time_from_month || 1)
    end

    # As RetirementPlan::FundingAccount, so a stream can never point at
    # another member's unshared account or another family's. Not limited to
    # funding types: a seeded repayment points at its loan.
    def account_is_in_the_users_finances
      return if account.nil? || retirement_plan.nil?
      return if retirement_plan.user.family.accounts.included_in_finances_for(retirement_plan.user).exists?(id: account.id)

      errors.add(:account, :invalid)
    end
end
