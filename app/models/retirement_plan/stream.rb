# Something a retirement plan spends or receives over a span of calendar years.
# The simulation reads these as RetirementPlan::Simulation::Stream.
#
# expense: recurring spending, drawn from the portfolio once retired.
# income:  a pension or similar, set against that spending once retired.
# one_off: a single amount out of the portfolio in its start year, or one
#          that comes round every so many years, such as a new car.
# one_off_income: the same coming in, such as an inheritance.
#
# Each end is a year, or tied to a milestone or retirement: it starts "from"
# or "after" it, ends "until" it or "through" it, moved by an offset in years.
class RetirementPlan::Stream < ApplicationRecord
  include RetirementPlan::Anchored

  KINDS = %w[expense income one_off one_off_income].freeze
  ONE_OFF_KINDS = %w[one_off one_off_income].freeze
  AMOUNT_PERIODS = %w[year month].freeze
  # Either side of inflation. Mirrors the database check.
  GROWTH_LIMIT = BigDecimal("0.2")
  START_EDGES = %w[from after].freeze
  END_EDGES = %w[until through].freeze
  OFFSET_LIMIT = 30
  SOURCES = %w[seeded_living_costs seeded_loan manual].freeze

  belongs_to :retirement_plan
  # The loan a seeded repayment came from. Kept when the account goes: the
  # user may have edited the stream since.
  belongs_to :account, optional: true

  anchors :start, milestone: :start_milestone, retirement: :start_at_retirement
  anchors :end, milestone: :end_milestone, retirement: :end_at_retirement

  before_validation :default_currency, on: :create
  before_validation :drop_settings_of_other_kinds
  before_validation :annualize_amount, if: -> { @entered_amount }
  before_validation :value_amount_today, if: -> { will_save_change_to_annual_amount? || will_save_change_to_indexed? || one_off_paid_now? }
  before_validation :date_one_off, if: :one_off_paid_now?
  after_save { @entered_amount = nil }

  validates :name, presence: true
  validates :currency, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :source, inclusion: { in: SOURCES }
  validates :annual_amount, numericality: { greater_than: 0 }
  validates :start_year, :end_year, numericality: { only_integer: true }, allow_nil: true
  validates :valued_on, presence: true
  validates :amount_period, inclusion: { in: AMOUNT_PERIODS }
  validates :growth_rate, numericality: { greater_than_or_equal_to: -GROWTH_LIMIT, less_than_or_equal_to: GROWTH_LIMIT }
  validates :every_years, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 100 }, allow_nil: true
  validate :growth_input_is_a_number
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

  # As RetirementPlan::Simulation::Stream reads them; nil for a plain year.
  def start_link
    [ start_anchor, start_edge, start_offset_years ] if start_anchor
  end

  def end_link
    [ end_anchor, end_edge, end_offset_years ] if end_anchor
  end

  # A loan's repayments, unless the user made the line something else.
  def repayment?
    source == "seeded_loan" && kind == "expense"
  end

  # The amount as entered: a month's for a monthly line, otherwise
  # #annual_amount. Written with its period, in either order; the yearly
  # figure is worked out on validation.
  def amount
    return @entered_amount if @entered_amount

    amount_period == "month" && annual_amount ? annual_amount / 12 : annual_amount
  end

  def amount=(amount)
    @entered_amount = amount.to_s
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

  # The amount in `currency` at the rate on `date`. Raises
  # Money::ConversionError when there is no rate. A seeded stream is today's
  # spending, which the contribution already nets before retirement; one the
  # user has given another type counts as their own line until it is an
  # expense again.
  def to_simulation_stream(currency:, date:)
    amount = Money.new(annual_amount, self.currency).exchange_to(currency, date: date).amount
    RetirementPlan::Simulation::Stream.new(kind:, annual_amount: amount, start_year:, end_year:, indexed:,
                                           valued_on:, seeded: source != "manual" && kind == "expense", growth_rate:, every_years:,
                                           repayment: repayment?, start_link:, end_link:)
  end

  private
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
      if one_off?
        self.amount_period = "year"
        self.end_year = self.end_anchor = nil if every_years.nil?
      else
        self.every_years = nil
      end
      self.growth_rate = 0 unless indexed

      self.start_year = nil if start_anchor
      self.end_year = nil if end_anchor
      self.start_offset_years ||= 0
      self.end_offset_years ||= 0
    end

    # Only the plan's own milestones, and no years ahead of one that waits on
    # money, which nobody knows until it comes.
    def milestones_can_place_it
      { start: start_milestone_id, end: end_milestone_id }.each do |side, id|
        next if id.nil?

        if !retirement_plan&.custom_milestones&.exists?(id: id)
          errors.add(:"#{side}_milestone", :invalid)
        elsif public_send(:"#{side}_offset_years").to_i.negative? && !retirement_plan.dated_milestone?(id)
          errors.add(:"#{side}_offset_years", :before_an_amount)
        end
      end
    end

    # Text that is no number goes on as it is, for the validation to refuse.
    def annualize_amount
      entered = BigDecimal(@entered_amount.strip, exception: false)
      self.annual_amount = entered && amount_period == "month" ? entered * 12 : @entered_amount
    end

    def growth_input_is_a_number
      errors.add(:growth_rate, :not_a_number) if @growth_input && indexed
    end

    def ends_no_earlier_than_it_starts
      return if start_year.blank? || end_year.blank? || end_year >= start_year

      errors.add(:end_year, :greater_than_or_equal_to, count: start_year)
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
