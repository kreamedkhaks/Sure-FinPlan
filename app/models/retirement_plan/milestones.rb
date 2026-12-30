# The milestones on the way to financial independence: the months
# the portfolio reaches a quarter, a half, three quarters and all of the FI
# number, and Coast FI.
#
# Pure, like RetirementPlan::Simulation: it reads the simulation's figures and
# is handed everything else, and nothing here reads the clock, the database or
# the current request.
#
# Everything is compared in today's money, at the end of each month: the FI
# number is today's spending over the withdrawal rate, so each value is set
# against it after inflation.
#
# Coast FI is the first month from which the portfolio, with no further saving,
# would grow at the real return to the FI number by retirement:
#
#   value(t) >= FI / (1 + real)^(retirement - t)
#
# where real = (1 + r) / (1 + i) - 1, and t and the retirement date are in years
# (RetirementPlan::Simulation.year_position).
class RetirementPlan::Milestones
  FRACTIONS = { "fi_25" => BigDecimal("0.25"), "fi_50" => BigDecimal("0.5"), "fi_75" => BigDecimal("0.75"), "fi_100" => BigDecimal("1") }.freeze

  # `year` and `month` are nil when the milestone was already passed or is never
  # reached within the plan; `reached_already` tells the two apart.
  #
  # The four FI milestones are always present. Coast FI is left out entirely,
  # not given a nil year, when there is no retirement date or its year is
  # already past: there is no saving year to coast from. A caller must read a
  # missing `coast` as "not applicable", never as reached.
  Milestone = Data.define(:key, :year, :month, :age, :reached_already) do
    def initialize(key:, year:, age:, reached_already:, month: nil) = super
  end

  # @param values [Enumerable] each month from the reference date's, counted as
  #   RetirementPlan::Timeline.month_at does, with what the savings come to as
  #   it ends, in today's money
  # @param retirement_on [Date, nil] the plan's date, which Coast FI runs to
  # @param path_retirement_on [Date] when the path the values are of retires,
  #   which in FIRE mode can be before the plan's date and ends the saving
  # @param value_at_retirement what that path holds on the day
  def initialize(values:, as_of:, current_assets:, fi_number:, expected_annual_return:, inflation_rate:, retirement_on:, birth_year:, path_retirement_on: retirement_on, value_at_retirement: nil)
    # Required: every milestone reached in a year carries the age it is
    # reached at. RetirementPlan#milestones only calls this for a plannable
    # plan, which has one.
    raise ArgumentError, "birth_year is required" if birth_year.nil?

    @values = values
    @as_of = as_of
    @current_assets = current_assets.to_d
    @fi_number = fi_number&.to_d
    @real_growth = (1 + expected_annual_return.to_d) / (1 + inflation_rate.to_d)
    @retirement_on = retirement_on
    @path_retirement_on = path_retirement_on
    @value_at_retirement = value_at_retirement
    @birth_year = birth_year
  end

  def all
    return [] if @fi_number.nil? || !@fi_number.positive?

    FRACTIONS.map { |key, fraction| fi_milestone(key, @fi_number * fraction) } + [ coast ].compact
  end

  private
    def fi_milestone(key, amount)
      return milestone(key, nil, reached_already: true) if @current_assets >= amount

      at, = @values.find { |month, value| value >= amount || (month == retirement_month && held_at_retirement?(amount)) }
      milestone(key, at, reached_already: false)
    end

    # Only the months of saving count: once retired, on the plan's date or on
    # the path's if earlier, there is nothing left to coast on. A retirement
    # year already past leaves none at all.
    def coast
      return nil if @retirement_on.nil? || @retirement_on.year < @as_of.year
      return milestone("coast", nil, reached_already: true) if @current_assets >= coast_target(position(@as_of))

      saving_until = position([ @retirement_on, @path_retirement_on ].compact.min)
      at, = @values.lazy.take_while { |month, _| ended(month) <= saving_until }.find { |month, value| value >= coast_target(ended(month)) }
      milestone("coast", at || (retirement_month if held_at_retirement?(@fi_number)), reached_already: false)
    end

    # Whether a plan retiring inside a month has `amount` on that day. The
    # month ends later, after growth and spending in retirement: Coast FI has
    # to be reached without that growth, and that spending does not undo a
    # number already reached.
    def held_at_retirement?(amount)
      return false if @retirement_on.nil? || @value_at_retirement.nil? || @path_retirement_on != @retirement_on

      @value_at_retirement >= amount
    end

    def retirement_month
      RetirementPlan::Timeline.month_at(@retirement_on.year, @retirement_on.month) if @retirement_on
    end

    # The value at a time that grows to the FI number by retirement. Nothing is
    # left to grow once it has passed.
    def coast_target(time)
      left = position(@retirement_on) - time
      left.positive? ? @fi_number / @real_growth.power(left, 20) : @fi_number
    end

    def ended(month)
      BigDecimal(month + 1) / 12
    end

    def position(date)
      RetirementPlan::Simulation.year_position(date)
    end

    def milestone(key, at, reached_already:)
      year, month = at && RetirementPlan::Timeline.date_of(at).values
      Milestone.new(key: key, year: year, month: month, age: year && year - @birth_year, reached_already: reached_already)
    end
end
