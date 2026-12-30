# When each of a plan's milestones happens, and the simulation that follows.
#
# Pure, like RetirementPlan::Simulation, which it builds: every input is
# handed in.
#
# The two depend on each other: a stream can start when net worth reaches an
# amount, and that stream then moves net worth. So milestones are settled one
# at a time, earliest first. An amount is judged on a year's end and what is
# tied to it changes only the years after, so settling one leaves every
# earlier year, and every milestone settled before it, as it was.
#
# Once reached, a milestone stays reached. Criteria are read strictly from the
# first to the last: "a or b and c" is "(a or b) and c".
class RetirementPlan::Timeline
  # The plan's own retirement, which streams and criteria can name like any
  # milestone.
  RETIREMENT = "retirement"
  # Years of living costs a multiple is taken of, on average.
  SPENDING_YEARS = 3

  Milestone = Data.define(:id, :criteria)

  # `subject` :year compares the calendar year, :milestone another milestone's
  # moment moved by `offset` years, and :metric a figure of the plan against
  # `amount`: "today" in today's money, "future" in the money of the year, or a
  # "multiple" of living costs. The metric "account" is what `account_id` holds.
  Criterion = Data.define(:subject, :operator, :joiner, :year, :milestone_id, :offset, :metric, :target, :amount, :account_id) do
    def initialize(subject:, operator:, joiner: "and", year: nil, milestone_id: nil, offset: 0, metric: nil, target: nil, amount: nil, account_id: nil)
      super
    end
  end

  # `year` is the year it happens in and `from` the first whole year after it:
  # the same year for a date, which falls on 1 January, and the next for an
  # amount met at a year's end.
  Moment = Data.define(:year, :from, :reached_already) do
    def initialize(year:, from: year, reached_already: false)
      super
    end
  end

  # What the user holds outside the plan's savings, and owes, in today's money:
  # each a hash of year ends, with today's under :today.
  Wealth = Data.define(:other, :debts)

  # The milestones dates alone decide, whatever the money does.
  class Calendar
    attr_reader :first_year, :last_year

    def initialize(milestones:, retirement_year:, first_year:, last_year:)
      @milestones = milestones.index_by(&:id)
      @retirement_year = retirement_year
      @first_year = first_year
      @last_year = last_year
    end

    def moments
      dated = @milestones.values.select { |milestone| dated?(milestone.id) }.to_h { |milestone| [ milestone.id, moment(year_of(milestone.id)) ] }
      { RETIREMENT => moment(@retirement_year) }.merge(dated).compact
    end

    # Milestones that wait on each other count as dated: no money moves them.
    def dated?(id, seen = [])
      return true if id == RETIREMENT || seen.include?(id) || !@milestones.key?(id)

      @milestones[id].criteria.all? do |criterion|
        case criterion.subject
        when "year" then true
        when "milestone" then dated?(criterion.milestone_id, seen + [ id ])
        else false
        end
      end
    end

    private
      def moment(year)
        Moment.new(year: year, reached_already: year < first_year) if year && year <= last_year
      end

      # Nil when it never comes, as for milestones that wait on each other.
      def year_of(id, seen = [])
        return @retirement_year if id == RETIREMENT
        return if seen.include?(id) || !@milestones.key?(id)

        criteria = @milestones[id].criteria
        others = criteria.filter_map(&:milestone_id).uniq.index_with { |other| year_of(other, seen + [ id ]) }.compact
        starts = criteria.filter_map { |c| c.subject == "year" ? c.year : others[c.milestone_id]&.+(c.offset) }

        ([ first_year, *starts ].min..last_year).find do |year|
          RetirementPlan::Timeline.met?(criteria) do |criterion|
            if criterion.subject == "year"
              RetirementPlan::Timeline.compare_date(criterion.operator, year, criterion.year)
            else
              RetirementPlan::Timeline.compare_date(criterion.operator, year, others[criterion.milestone_id]&.+(criterion.offset))
            end
          end
        end
      end
  end

  class << self
    # `account_detail` is a RetirementPlan::Simulation::Accounts with every
    # account on its own, for milestones that follow one.
    def simulate(milestones: [], wealth: nil, account_detail: nil, **inputs)
      return RetirementPlan::Simulation.new(**inputs) if milestones.empty? && inputs.fetch(:streams).none?(&:linked?)

      new(milestones:, wealth:, account_detail:, **inputs).simulation
    end

    # RetirementPlan::Simulation.last_spending_year, with each stream tied to
    # a date where its milestone puts it. Spending that waits on money may
    # never start, so it is not counted.
    def last_spending_year(streams, last_year, first_year:, milestones: [], retirement_year: first_year)
      if streams.any?(&:linked?)
        moments = Calendar.new(milestones:, retirement_year:, first_year:, last_year:).moments
        streams = settle(streams, moments)
      end
      RetirementPlan::Simulation.last_spending_year(streams, last_year, first_year: first_year)
    end

    # The streams with the years their milestones give them. One whose start
    # is never reached is left out; one whose end is never reached runs on.
    # Income until retirement is paid up to the day itself when the plan
    # retires partway through a year (`splits_retirement`).
    def settle(streams, moments, splits_retirement: false)
      streams.filter_map do |stream|
        next stream unless stream.linked?

        start_year = stream.start_year
        end_year = stream.end_year
        if stream.start_link
          start_year = start_of(stream.start_link, moments) || next
        end
        end_year = end_of(stream.end_link, moments) if stream.end_link
        working = splits_retirement && stream.kind == "income" && stream.end_link == [ RETIREMENT, "until", 0 ] && moments.key?(RETIREMENT)
        end_year = moments[RETIREMENT].year if working
        next if start_year && end_year && end_year < start_year

        stream.with(start_year:, end_year:, start_link: nil, end_link: nil, working:)
      end
    end

    # The first year of something that starts at a milestone: its own, or
    # "after" it the next one.
    def start_of(link, moments)
      id, edge, offset = link
      moment = moments[id] or return
      (edge == "after" ? moment.year + 1 : moment.from) + offset
    end

    # The last year of something that ends at a milestone: the one before it,
    # or "through" it its own.
    def end_of(link, moments)
      id, edge, offset = link
      moment = moments[id] or return
      (edge == "through" ? moment.year : moment.from - 1) + offset
    end

    def met?(criteria)
      criteria.each_with_index.reduce(false) do |met, (criterion, index)|
        holds = yield(criterion)
        next holds if index.zero?

        criterion.joiner == "or" ? met || holds : met && holds
      end
    end

    # A moment that never comes is one every year is before.
    def compare_date(operator, year, date)
      return operator == "before" if date.nil?

      case operator
      when "before" then year < date
      when "after" then year > date
      else year >= date
      end
    end
  end

  def initialize(milestones:, wealth:, account_detail: nil, **inputs)
    @milestones = milestones
    @account_detail = account_detail
    @wealth = wealth
    @inputs = inputs
    @first_year = inputs.fetch(:as_of).year
    @last_year = inputs.fetch(:birth_year) + inputs.fetch(:end_age)
  end

  def simulation
    calendar = Calendar.new(milestones: @milestones, retirement_year: @inputs.fetch(:retirement_year), first_year: @first_year, last_year: @last_year)
    moments = calendar.moments
    waiting = @milestones.reject { |milestone| calendar.dated?(milestone.id) }

    loop do
      simulation = RetirementPlan::Simulation.new(**@inputs, streams: self.class.settle(@inputs.fetch(:streams), moments, splits_retirement: @inputs[:retirement_on].present?), moments: moments)
      reached = next_reached(waiting, simulation, moments)
      return simulation if reached.empty?

      moments = moments.merge(reached)
      waiting = waiting.reject { |milestone| reached.key?(milestone.id) }
    end
  end

  private
    # The milestones met at the earliest point any of them is. A year is
    # looked at twice: as it starts, on the money the last one ended with, and
    # as it ends.
    def next_reached(waiting, simulation, moments)
      return {} if waiting.empty?

      (@first_year..@last_year).each do |year|
        [ false, true ].each do |ended|
          from = ended ? year + 1 : year
          met = waiting.select { |milestone| met_in?(milestone, simulation, moments, year, from) }
          next if met.empty?

          moment = Moment.new(year: year, from: from, reached_already: from == @first_year)
          return met.to_h { |milestone| [ milestone.id, moment ] }
        end
      end
      {}
    end

    # Whether a milestone is met in `year`: as it starts when `from` is the
    # same year, as it ends when `from` is the next. Dates go by the year, and
    # money by what the year before `from` ended with.
    def met_in?(milestone, simulation, moments, year, from)
      self.class.met?(milestone.criteria) do |criterion|
        case criterion.subject
        when "year" then self.class.compare_date(criterion.operator, year, criterion.year)
        when "milestone"
          other = moments[criterion.milestone_id]
          # One met at a year's end is followed at a year's end.
          now = other && other.from > other.year ? from : year
          self.class.compare_date(criterion.operator, now, other && other.from + criterion.offset)
        else metric_met?(criterion, simulation, from)
        end
      end
    end

    def metric_met?(criterion, simulation, from)
      value = criterion.metric == "account" ? held_in(criterion.account_id, simulation, from) : figure(criterion.metric, simulation, from)
      target = target_of(criterion, simulation, from)
      return false if value.nil? || target.nil?

      case criterion.operator
      when "reaches" then value >= target
      when "exceeds" then value > target
      when "falls_to" then value <= target
      when "falls_below" then value < target
      end
    end

    # In today's money.
    def figure(metric, simulation, from)
      ended = from == @first_year ? :today : from - 1
      savings = ended == :today ? simulation.current_assets : simulation.rows[ended - @first_year].end_value_real

      case metric
      when "savings" then savings
      when "net_worth" then savings + (@wealth ? @wealth.other.fetch(ended) : 0)
      when "debt" then @wealth ? @wealth.debts.fetch(ended) : 0
      when "spending" then living_costs(simulation, [ from - 1, @first_year ].max, 1)
      end
    end

    # What an account holds, in today's money: nil for one that doesn't fund
    # the plan.
    def held_in(account_id, simulation, from)
      return unless @account_detail&.balances&.key?(account_id)
      return @account_detail.balances.fetch(account_id) if from == @first_year

      detail = by_account(simulation)
      detail.real_balance(detail.rows[from - 1 - @first_year], account_id)
    end

    # Kept for the simulation being looked at; settling a milestone makes
    # another.
    def by_account(simulation)
      return @by_account if @by_account&.simulation.equal?(simulation)

      @by_account = RetirementPlan::AccountProjection.new(simulation: simulation, pool: @account_detail.pool, balances: @account_detail.balances)
    end

    # Nil for a multiple of living costs the plan does not have.
    def target_of(criterion, simulation, from)
      case criterion.target
      when "future" then criterion.amount / (from == @first_year ? 1 : simulation.inflation_to_end_of(from - 1))
      when "multiple" then living_costs(simulation, [ from - 1, @first_year ].max, SPENDING_YEARS)&.*(criterion.amount)
      else criterion.amount
      end
    end

    # The average over the years up to `year`, as many of them as the plan has.
    def living_costs(simulation, year, years)
      costs = ([ year - years + 1, @first_year ].max..year).map { |past| simulation.living_costs_in(past) }
      average = costs.sum / costs.size
      average if average.positive?
    end
end
