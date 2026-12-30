# FIRE mode: the earliest month the plan's owner can retire in and still have
# the money last to the end age, on expected returns.
#
# Every whole year from the reference year to the end-age year is tried in
# turn, retiring as it starts. The other months of the year before the first
# that lasts are then tried as well, as one of them may already do. A scan
# rather than a search: with dated income and spending, lasting from one year
# does not guarantee lasting from every later one, so a bisection could step
# over the answer. The plan is at most a hundred-odd years long, so the scan is
# cheap.
#
# No year after the last one with spending is tried: a retirement with
# nothing to fund would last on no money at all.
#
# Pure, like RetirementPlan::Simulation, which it runs.
class RetirementPlan::Solver
  # `retirement_on` is the first of a month, or nil to retire now.
  # `retirement_year` nil when no year lasts; `depletion_age` then says when
  # the money runs out retiring at the last year tried (nil with no spending).
  Result = Data.define(:retirement_year, :retirement_age, :depletion_age, :retirement_on) do
    def initialize(retirement_year:, retirement_age:, depletion_age:, retirement_on: nil) = super
  end

  def initialize(**simulation_inputs)
    @inputs = simulation_inputs
  end

  def call
    last_try = nil

    (first_year..last_year_to_try).each do |year|
      starts = Date.new(year, 1, 1) if year > first_year
      last_try = simulation(year, starts)
      return answer(year, starts && (month_before(starts) || starts)) if last_try.survives?
    end

    Result.new(retirement_year: nil, retirement_age: nil, depletion_age: last_try&.depletion_age)
  end

  private
    def answer(year, on)
      year = on.year if on
      Result.new(retirement_year: year, retirement_on: on, retirement_age: year - birth_year, depletion_age: nil)
    end

    # The first month that lasts of the year before one, but for its January,
    # which didn't.
    def month_before(starts)
      (2..12).map { |month| Date.new(starts.year - 1, month, 1) }
        .find { |on| on > @inputs.fetch(:as_of) && simulation(on.year, on).survives? }
    end

    def simulation(year, on)
      RetirementPlan::Timeline.simulate(**@inputs, retirement_year: year, retirement_on: on)
    end

    def first_year
      @inputs.fetch(:as_of).year
    end

    def birth_year
      @inputs.fetch(:birth_year)
    end

    def last_year_to_try
      RetirementPlan::Timeline.last_spending_year(@inputs.fetch(:streams), birth_year + @inputs.fetch(:end_age), first_year: first_year, milestones: @inputs.fetch(:milestones, [])) || (first_year - 1)
    end
end
