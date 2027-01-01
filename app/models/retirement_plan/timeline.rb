# When each of a plan's milestones happens, and the simulation that follows.
#
# Pure, like RetirementPlan::Simulation, which it builds: every input is
# handed in.
#
# The two depend on each other: a stream can start when net worth reaches an
# amount, and that stream then moves net worth. So milestones are settled one
# at a time, earliest first. An amount is judged on a month's end and what is
# tied to it changes only the months after. The year's tax is the one thing
# that reaches back, as it is paid evenly over all of its months, so what is
# settled is never looked at again.
#
# Months are counted from the year 0 to compare and move them: see .month_at.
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

  # `subject` :year compares with the start of a `month` of a year, :milestone another milestone's
  # moment moved by `offset` years, and :metric a figure of the plan against
  # `amount`: "today" in today's money, "future" in the money of the year, or a
  # "multiple" of living costs. The metric "account" is what `account_id` holds.
  Criterion = Data.define(:subject, :operator, :joiner, :year, :month, :milestone_id, :offset, :metric, :target, :amount, :account_id) do
    def initialize(subject:, operator:, joiner: "and", year: nil, month: 1, milestone_id: nil, offset: 0, metric: nil, target: nil, amount: nil, account_id: nil)
      super
    end

    def date
      RetirementPlan::Timeline.month_at(year, month)
    end
  end

  # The `year` and `month` it happens in, and in `from` the first whole month
  # after it, counted as .month_at does: the same month for a date, which falls
  # on its first day, and the next for an amount met at a month's end.
  Moment = Data.define(:year, :month, :from, :reached_already) do
    def initialize(year:, month: 1, from: RetirementPlan::Timeline.month_at(year, month), reached_already: false)
      super
    end

    def at
      RetirementPlan::Timeline.month_at(year, month)
    end

    # The first whole year from it on: its own when it comes in January.
    def next_year
      (from / 12.0).ceil
    end
  end

  # What the user holds outside the plan's savings, and owes, in today's money:
  # each by month, as it ends, with today's under :today.
  # `settling` gives the same with what the plan buys at the moments it is
  # handed; nil where that waits for no milestone.
  Wealth = Data.define(:other, :debts, :settling) do
    def initialize(other:, debts:, settling: nil)
      super
    end

    def settle(moments)
      settling ? settling.call(moments) : self
    end
  end

  # The milestones dates alone decide, whatever the money does.
  class Calendar
    # The years are whole ones, but that the first starts in `first_month`.
    def initialize(milestones:, retirement_year:, first_year:, last_year:, retirement_month: 1, first_month: 1)
      @milestones = milestones.index_by(&:id)
      @retirement = RetirementPlan::Timeline.month_at(retirement_year, retirement_month) if retirement_year
      @first = RetirementPlan::Timeline.month_at(first_year, first_month) if first_year
      @last = RetirementPlan::Timeline.month_at(last_year, 12) if last_year
    end

    def moments
      dated = @milestones.values.select { |milestone| dated?(milestone.id) }.to_h { |milestone| [ milestone.id, moment(month_of(milestone.id)) ] }
      { RETIREMENT => moment(@retirement) }.merge(dated).compact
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
      def moment(at)
        Moment.new(**RetirementPlan::Timeline.date_of(at), reached_already: at < @first) if at && at <= @last
      end

      # Nil when it never comes, as for milestones that wait on each other.
      def month_of(id, seen = [])
        return @retirement if id == RETIREMENT
        return if seen.include?(id) || !@milestones.key?(id)

        criteria = @milestones[id].criteria
        others = criteria.filter_map(&:milestone_id).uniq.index_with { |other| month_of(other, seen + [ id ]) }.compact
        starts = criteria.filter_map { |c| c.subject == "year" ? c.date : others[c.milestone_id]&.+(c.offset * 12) }

        ([ @first, *starts ].min..@last).find do |month|
          RetirementPlan::Timeline.met?(criteria) do |criterion|
            if criterion.subject == "year"
              RetirementPlan::Timeline.compare_date(criterion.operator, month, criterion.date)
            else
              RetirementPlan::Timeline.compare_date(criterion.operator, month, others[criterion.milestone_id]&.+(criterion.offset * 12))
            end
          end
        end
      end
  end

  class << self
    def month_at(year, month = 1)
      year * 12 + month - 1
    end

    def date_of(at)
      { year: at / 12, month: at % 12 + 1 }
    end

    # `account_detail` is a RetirementPlan::Simulation::Accounts with every
    # account on its own, for milestones that follow one.
    def simulate(milestones: [], wealth: nil, account_detail: nil, **inputs)
      return RetirementPlan::Simulation.new(**inputs) if milestones.empty? && inputs.fetch(:streams).none?(&:linked?) && !inputs[:accounts]&.strategy&.linked?

      new(milestones:, wealth:, account_detail:, **inputs).simulation
    end

    # RetirementPlan::Simulation.last_spending_year, with each stream tied to
    # a date where its milestone puts it. Spending that waits on money may
    # never start, so it is not counted.
    def last_spending_year(streams, last_year, first_year:, milestones: [], retirement_year: first_year, retirement_month: 1)
      if streams.any?(&:linked?)
        moments = Calendar.new(milestones:, retirement_year:, retirement_month:, first_year:, last_year:).moments
        streams = settle(streams, moments)
      end
      RetirementPlan::Simulation.last_spending_year(streams, last_year, first_year: first_year)
    end

    # The streams with the months their milestones give them. One whose start
    # is never reached is left out; one whose end is never reached runs on.
    # Income until retirement is paid up to the day itself when the plan
    # retires partway through a year (`splits_retirement`).
    def settle(streams, moments, splits_retirement: false)
      streams.flat_map do |stream|
        next stream unless stream.linked?
        next stream.purchase.streams(moments) if stream.purchase

        next [] if stream.start_link && start_of(stream.start_link, moments).nil?

        starts = stream.start_link ? start_of(stream.start_link, moments) : stream.start_year && month_at(stream.start_year, stream.start_month || 1)
        ends = stream.end_link ? end_of(stream.end_link, moments) : stream.end_year && month_at(stream.end_year, stream.end_month || 12)
        working = splits_retirement && stream.kind == "income" && stream.end_link == [ RETIREMENT, "until", 0 ] && moments.key?(RETIREMENT)
        ends = month_at(moments[RETIREMENT].year, 12) if working
        next [] if starts && ends && ends < starts

        stream.with(**edge_of(:start, starts), **edge_of(:end, ends), start_link: nil, end_link: nil, part_time: stream.part_time&.settle(moments), working:)
      end
    end

    # The first month of something that starts at a milestone: its own, or
    # "after" it the same one a year later.
    def start_of(link, moments)
      id, edge, offset = link
      moment = moments[id] or return
      moment.from + (edge == "after" ? offset + 1 : offset) * 12
    end

    # The last month of something that ends at a milestone: the one before it,
    # or "through" it the last of its year.
    def end_of(link, moments)
      id, edge, offset = link
      moment = moments[id] or return
      (edge == "through" ? month_at(moment.year, 12) : moment.from - 1) + offset * 12
    end

    def met?(criteria)
      criteria.each_with_index.reduce(false) do |met, (criterion, index)|
        holds = yield(criterion)
        next holds if index.zero?

        criterion.joiner == "or" ? met || holds : met && holds
      end
    end

    # A moment that never comes is one every month is before. "after" is a year
    # after.
    def compare_date(operator, month, date)
      return operator == "before" if date.nil?

      case operator
      when "before" then month < date
      when "after" then month >= date + 12
      else month >= date
      end
    end

    # The :start or :end of a stream as its year and month. The month is nil
    # where that says the same: January at the start and December at the end.
    def edge_of(side, at)
      date = at ? date_of(at) : { year: nil, month: nil }
      { "#{side}_year": date[:year], "#{side}_month": (date[:month] unless date[:month] == { start: 1, end: 12 }.fetch(side)) }
    end
  end

  def initialize(milestones:, wealth:, account_detail: nil, **inputs)
    @milestones = milestones
    @account_detail = account_detail
    @wealth = wealth
    @inputs = inputs
    as_of = inputs.fetch(:as_of)
    @first_year = as_of.year
    @last_year = inputs.fetch(:birth_year) + inputs.fetch(:end_age)
    @first = self.class.month_at(as_of.year, as_of.month)
    @last = self.class.month_at(@last_year, 12)
  end

  def simulation
    calendar = Calendar.new(milestones: @milestones, retirement_year: @inputs.fetch(:retirement_year), retirement_month: @inputs[:retirement_on]&.month || 1,
                            first_year: @first_year, first_month: @inputs.fetch(:as_of).month, last_year: @last_year)
    moments = calendar.moments
    waiting = @milestones.reject { |milestone| calendar.dated?(milestone.id) }
    since = @first

    loop do
      simulation = RetirementPlan::Simulation.new(**@inputs, streams: self.class.settle(@inputs.fetch(:streams), moments, splits_retirement: @inputs[:retirement_on].present?), moments: moments)
      @held = @wealth&.settle(moments)
      reached = next_reached(waiting, simulation, moments, since)
      return simulation if reached.empty?

      moments = moments.merge(reached)
      since = reached.values.first.at
      waiting = waiting.reject { |milestone| reached.key?(milestone.id) }
    end
  end

  private
    # The milestones met at the earliest point any of them is, `since` a month.
    # Each month is looked at twice: as it starts, on the money the last one
    # ended with, and as it ends.
    def next_reached(waiting, simulation, moments, since)
      return {} if waiting.empty?

      (since..@last).each do |month|
        [ month, month + 1 ].each do |from|
          met = waiting.select { |milestone| met_in?(milestone, simulation, moments, month, from) }
          next if met.empty?

          moment = Moment.new(**self.class.date_of(month), from: from, reached_already: from == @first)
          return met.to_h { |milestone| [ milestone.id, moment ] }
        end
      end
      {}
    end

    # Whether a milestone is met in `month`: as it starts when `from` is the
    # same month, as it ends when `from` is the next. Dates go by the month, and
    # money by what the month before `from` ended with.
    def met_in?(milestone, simulation, moments, month, from)
      self.class.met?(milestone.criteria) do |criterion|
        case criterion.subject
        when "year" then self.class.compare_date(criterion.operator, month, criterion.date)
        when "milestone"
          other = moments[criterion.milestone_id]
          # One met at a month's end is followed at a month's end.
          now = other && other.from > other.at ? from : month
          self.class.compare_date(criterion.operator, now, other && other.from + criterion.offset * 12)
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
      ended = from == @first ? :today : from - 1

      case metric
      when "savings" then savings_at(ended, simulation)
      when "net_worth" then savings_at(ended, simulation) + (@held ? @held.other[ended] : 0)
      when "debt" then @held ? @held.debts[ended] : 0
      when "spending" then living_costs(simulation, year_before(from), 1)
      end
    end

    def savings_at(ended, simulation)
      ended == :today ? simulation.current_assets : simulation.real_value_in(*self.class.date_of(ended).values)
    end

    # The year of the month before one, or the plan's first.
    def year_before(from)
      [ (from - 1) / 12, @first_year ].max
    end

    # What an account holds, in today's money: nil for one that doesn't fund
    # the plan.
    def held_in(account_id, simulation, from)
      return unless @account_detail&.balances&.key?(account_id)
      return @account_detail.balances.fetch(account_id) if from == @first

      by_account(simulation).real_balance_in(*self.class.date_of(from - 1).values, account_id)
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
      when "future" then criterion.amount / (from == @first ? 1 : simulation.inflation_to_end_of(*self.class.date_of(from - 1).values))
      when "multiple" then living_costs(simulation, year_before(from), SPENDING_YEARS)&.*(criterion.amount)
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
