# Searches for the tax strategy, and the withdrawal order with it, that serves a
# plan's goal best.
#
# Every try is the whole plan simulated again, on the expected path, retiring
# when the plan does. A first round goes through what to aim for, every mix of
# conversions, shielding and harvesting, and the common strategies, so that no
# search ends below one of those. The best few are then tried in
# other withdrawal orders, with each limit, and with ages and caps. A plan that
# runs short never ranks above one that lasts.
#
# A thorough search takes minutes, so it can be done a part at a time: see
# #advance.
class RetirementPlan::Optimizer
  # What a goal goes by, and whether more of it is better.
  GOALS = { "taxes" => [ :taxes_and_penalties, -1 ], "estate" => [ :net_estate, 1 ], "net_worth" => [ :net_worth, 1 ], "rate" => [ :effective_rate, -1 ],
            "required" => [ :required, -1 ], "surcharges" => [ :surcharges, -1 ], "health" => [ :health, -1 ] }.freeze
  # Those with nothing to lower unless the plan has insurance that goes by income.
  HEALTH_GOALS = %w[surcharges health].freeze
  DEFAULT_GOAL = "estate".freeze
  # The smallest difference in a goal that is not rounding.
  NOTABLE = Hash.new(100).merge(effective_rate: BigDecimal("0.0005")).freeze

  # How far a search goes. `aims` are the kinds of target tried, `refined` how
  # many of the best are taken further, and `rounds` how often, each on what the
  # last one found. With `every_order` all targets are tried in every order.
  Depth = Data.define(:brackets, :aims, :refined, :rounds, :ages, :every_order)
  DEPTHS = {
    "quick" => Depth.new(brackets: [ 12, 22, 24 ], aims: [], refined: 1, rounds: 1, ages: [], every_order: false),
    "standard" => Depth.new(brackets: RetirementPlan::TaxStrategies::STRATEGY_BRACKETS, aims: [], refined: 4, rounds: 1, ages: [ 65, 70, 75 ], every_order: false),
    "deep" => Depth.new(brackets: RetirementPlan::TaxStrategies::STRATEGY_BRACKETS, aims: %w[surcharge subsidy], refined: 8, rounds: 2, ages: [ 60, 65, 70, 75 ], every_order: false),
    "extreme" => Depth.new(brackets: RetirementPlan::TaxStrategies::STRATEGY_BRACKETS, aims: %w[surcharge subsidy income], refined: 15, rounds: 2, ages: [ 55, 60, 65, 70, 75, 80 ], every_order: true)
  }.freeze
  DEFAULT_DEPTH = "standard".freeze

  INCOME_TARGETS = [ 25_000, 50_000, 75_000, 100_000, 150_000, 200_000 ].freeze
  # Beside the plan's own: the usual one, pre-tax money early so that less of it
  # is left to be forced out, and tax-free money before investments.
  ORDERS = [
    RetirementPlan::AccountPool::SOURCES,
    %i[cash pretax crypto taxable health roth_paid_in tax_free],
    %i[cash roth_paid_in tax_free crypto taxable pretax health]
  ].freeze
  YEARLY_CAPS = [ 25_000, 50_000, 100_000 ].freeze

  # `settings` are the plan's attributes that make it so. Money is in today's.
  # `health` is what income adds to the price of health insurance, less what it
  # takes off: nil without any that depends on it.
  Try = Data.define(:settings, :lasts, :depletion_year, :net_estate, :taxes, :net_worth, :penalties, :health, :effective_rate, :required, :surcharges) do
    def strategy?
      RetirementPlan::TaxStrategies.follows?(settings)
    end

    # What the lowest tax goes by: a strategy that locks money away can trade
    # tax for penalties, and both are paid.
    def taxes_and_penalties
      taxes + penalties
    end
  end

  # Required withdrawals that aren't spent, in an account that grows less than
  # one of the plan's investments: a strategy that has fewer of them gains by
  # that too, and not only by its tax. `gain` is what the best strategy would
  # still add to the goal with that money invested. The accounts are ids.
  Idle = Data.define(:held_in, :growth_rate, :invested_in, :gain)

  # Ends a part of a search that ran out of time.
  OutOfTime = Class.new(StandardError)
  private_constant :OutOfTime

  # The goals a plan can be searched for.
  def self.goals_for(plan)
    plan.health_coverage? ? GOALS.keys : GOALS.keys - HEALTH_GOALS
  end

  # Every try so far by what it tried, for a search to go on from later.
  attr_reader :tried

  # @param balance_sheet [BalanceSheet] what the rest of the net worth is
  # @param tried [Hash] an earlier search's #tried, of the same plan and day
  def initialize(plan, balance_sheet:, as_of:, goal: DEFAULT_GOAL, depth: DEFAULT_DEPTH, tried: {}, outlook: nil)
    @plan = plan
    @outlook = outlook
    @balance_sheet = balance_sheet
    @as_of = as_of
    @goal = goal
    @figure, @direction = GOALS.fetch(goal)
    @depth = DEPTHS.fetch(depth)
    @tried = tried.dup
  end

  # Whether there is anything to search: a plan that can be projected, with tax
  # by the brackets and an account to draw on.
  def possible?
    @plan.bracket_taxes? && @goal.in?(self.class.goals_for(@plan)) && outlook.simulation.present? && outlook.simulation.accounts.present?
  end

  # The plan as it is.
  def current
    @current ||= try(@plan.attributes.slice(*RetirementPlan::TaxStrategies::STRATEGY_ATTRIBUTES), @plan.withdrawal_sources)
  end

  # The same without a strategy, which is what every other is compared with.
  def without_strategy
    @without_strategy ||= try({}, @plan.withdrawal_sources)
  end

  # A strategy that wasn't searched for, such as one the user set.
  # @param settings [Hash] as in Try
  def attempt(settings)
    try(settings.except("withdrawal_order"), sources_in(settings))
  end

  # A try's years, for a chart.
  def path_of(one)
    RetirementPlan::StrategyPath.of(simulation: simulate(one.settings.except("withdrawal_order"), sources_in(one.settings)), net_worth: net_worth, terms: @plan.estate_terms)
  end

  # What is owned and owed beside the savings, which no strategy changes.
  def others
    @others ||= net_worth.at_end.then do |row|
      { property: row.property, other: row.vehicles + row.other, debts: row.debts }
    end
  end

  # Searches for up to about this many seconds. Whether it got to the end: if
  # not, a later one given #tried goes on from there.
  def advance(seconds:)
    @deadline = clock + seconds
    ranked
    idle
    true
  rescue OutOfTime
    false
  ensure
    @deadline = nil
  end

  # The best first, without those that come to the same as a simpler one.
  def ranked
    @ranked ||= @depth.rounds.times.reduce(first_round) do |found, _|
      found = further(found) { |one| other_orders(one) }
      found = further(found) { |one| [ *limits, *harvest_limits(one) ].map { |limit| changed(one, limit) } }
      further(found) { |one| refinements(one) }
    end
  end

  # How much better one try serves the goal than another.
  def gain_of(one, against: without_strategy)
    (one.public_send(@figure) - against.public_send(@figure)) * @direction
  end

  # Whether by more than rounding, or by lasting where the other doesn't.
  def better?(one, against: without_strategy)
    one.lasts == against.lasts ? gain_of(one, against: against) > NOTABLE[@figure] : one.lasts
  end

  # Nil when none of that money sits idle, or it makes no difference to the goal.
  def idle
    return unless @figure.in?(%i[net_estate net_worth])
    return if ranked.empty? || invested_in.nil? || outlook.simulation.records.none? { |record| record.accounts.reinvested.positive? }

    base, best = [ without_strategy, ranked.first ].map { |one| try(one.settings.except("withdrawal_order"), sources_in(one.settings), reinvested_to: invested_in.id) }
    Idle.new(held_in: held_in.id, growth_rate: held_in.growth_rate, invested_in: invested_in.id, gain: gain_of(best, against: base))
  end

  private
    def first_round
      orders = @depth.every_order ? self.orders : [ @plan.withdrawal_sources ]
      usual = RetirementPlan::CommonStrategies::ALL.values.select { |settings| (RetirementPlan::TaxStrategies::MODULES - useful).none? { |one| settings["strategy_#{one}"] } }
                                                   .map { |settings| try(settings, @plan.withdrawal_sources) }
      best_of(self.orders.map { |order| try({}, order) } + targets.product(modules, orders).map { |target, does, order| try({ **target, **does }, order) } + usual)
    end

    def further(found)
      best_of(found + found.select(&:strategy?).first(@depth.refined).flat_map { |one| yield(one) })
    end

    def targets
      aims = @depth.aims.flat_map do |aim|
        case aim
        when "surcharge" then RetirementPlan::HealthCosts::SURCHARGE_TIERS.map { |tier| { "strategy_target" => aim, "strategy_surcharge_tier" => tier } }
        when "subsidy" then RetirementPlan::HealthCosts::SUBSIDY_LIMITS.map { |limit| { "strategy_target" => aim, "strategy_subsidy_limit" => limit } }
        when "income" then INCOME_TARGETS.map { |amount| { "strategy_target" => aim, "strategy_income_target" => amount } }
        end
      end
      @depth.brackets.map { |rate| { "strategy_bracket" => rate } } + aims
    end

    # Every mix of what the plan has accounts for.
    def modules
      (1..useful.size).flat_map { |size| useful.combination(size).to_a }.map { |some| some.to_h { |one| [ "strategy_#{one}", true ] } }
    end

    def useful
      @useful ||= RetirementPlan::TaxStrategies::MODULES.select do |one|
        one == "harvests" ? pool.pots.any?(&:brokerage?) : pool.pots.any? { |pot| pot.tax == :deferred }
      end
    end

    def orders
      @orders ||= [ @plan.withdrawal_sources, *ORDERS ].uniq
    end

    def other_orders(one)
      (orders - [ sources_in(one.settings) ]).map { |order| try(one.settings.except("withdrawal_order"), order) }
    end

    # Each limit there is a reason for, and all of them together. A target is a
    # limit already.
    def limits
      @limits ||= begin
        each = [
          *(RetirementPlan::TaxStrategies::GAINS_BRACKETS.map { |rate| { "strategy_gains_limit" => rate } } + [ { "strategy_avoids_niit" => true } ] if pool.pots.any? { |pot| pot.source.in?(%i[crypto taxable]) }),
          *(RetirementPlan::HealthCosts::SURCHARGE_TIERS.map { |tier| { "strategy_surcharge_tier" => tier } } if @plan.health_coverage?(:medicare)),
          *(RetirementPlan::HealthCosts::SUBSIDY_LIMITS.map { |limit| { "strategy_subsidy_limit" => limit } } if @plan.health_coverage?(:marketplace))
        ]
        ceilings = each.grep_v(->(limit) { limit.key?("strategy_gains_limit") }).group_by { |limit| limit.keys.first }
        [ *each, ceilings.map { |name, some| name == "strategy_subsidy_limit" ? some.last : some.first }.reduce(:merge) ].compact.uniq
      end
    end

    # On harvested gains alone, in place of any limit on all of them, so that
    # conversions have the whole target.
    def harvest_limits(one)
      return [] unless one.settings["strategy_harvests"]

      RetirementPlan::TaxStrategies::GAINS_BRACKETS.map { |rate| { "strategy_gains_limit" => nil, "harvests_gains_limit" => rate } }
    end

    # Starting and stopping at an age, all of it or only the conversions, and a
    # most for each year.
    def refinements(one)
      ages = @depth.ages.select { |age| age > outlook.simulation.first_year - @plan.birth_year && age < @plan.end_age }
      converts, harvests = one.settings.values_at("strategy_converts", "strategy_harvests")
      changes = ages.flat_map { |age| [ { "strategy_from_age" => age }, { "strategy_until_age" => age } ] }
      changes += ages.flat_map { |age| [ { "conversions_from_age" => age }, { "conversions_until_age" => age } ] } if converts
      changes += YEARLY_CAPS.map { |cap| { "conversions_yearly_cap" => cap } } if converts && ages.any?
      changes += YEARLY_CAPS.map { |cap| { "harvests_yearly_cap" => cap } } if harvests && ages.any?
      changes.map { |change| changed(one, change) }
    end

    # With one thing more. Left as it is where the change is to its target, or
    # would start it after it stops.
    def changed(one, change)
      settings = one.settings.merge(change)
      target = RetirementPlan::TaxStrategies::TARGETS.fetch(one.settings["strategy_target"])
      settings[target] = one.settings[target]
      backwards = RetirementPlan::TaxStrategies::AGE_RANGES.any? { |from, to| settings[from] && settings[to] && settings[from] > settings[to] }
      backwards ? one : try(settings.except("withdrawal_order"), sources_in(settings))
    end

    def pool
      @plan.account_pool(as_of: @as_of).pool
    end

    def held_in
      pool.pots.find { |pot| pot.id == pool.reinvested_to }
    end

    def invested_in
      @invested_in ||= pool.pots.select { |pot| pot.brokerage? && net_growth(pot) > net_growth(held_in) }.max_by { |pot| net_growth(pot) }
    end

    def net_growth(pot)
      pot.growth_rate - pot.fee_rate
    end

    def net_worth
      @net_worth ||= outlook.net_worth(balance_sheet: @balance_sheet)
    end

    def outlook
      @outlook ||= RetirementPlan::Outlook.new(@plan, as_of: @as_of)
    end

    def sources_in(settings)
      settings.fetch("withdrawal_order").map(&:to_sym).presence || RetirementPlan::AccountPool::SOURCES
    end

    def simulate(strategy, sources, reinvested_to: nil)
      @plan.simulation_trying(strategy, sources: sources, as_of: @as_of, retirement_year: outlook.simulation.retirement_year, retirement_on: outlook.simulation.retirement_on,
                              reinvested_to: reinvested_to)
    end

    def try(strategy, sources, reinvested_to: nil)
      settings = settings_of(strategy, sources)
      @tried.fetch([ settings, reinvested_to ]) do |key|
        raise OutOfTime if @deadline && clock > @deadline

        @tried[key] = figures_of(settings, simulate(strategy, sources, reinvested_to: reinvested_to))
      end
    end

    def figures_of(settings, simulation)
      untaxed = simulation.untaxed_at_end
      savings = [ simulation.rows.last.end_value_real, 0 ].max
      estate = RetirementPlan::Estate.new(terms: @plan.estate_terms, savings: savings, untaxed: untaxed.fetch(:income), gain: untaxed.fetch(:gain), **others)
      taxes, income = simulation.lifetime_taxes, simulation.lifetime_income

      Try.new(settings: settings, lasts: simulation.survives?, depletion_year: simulation.depletion_year, net_estate: estate.net.round(2),
              taxes: taxes.round(2), net_worth: (estate.gross - estate.debts).round(2), penalties: simulation.lifetime_penalties.round(2),
              health: simulation.lifetime_health&.round(2), effective_rate: income.positive? ? (taxes / income).round(6) : BigDecimal("0"),
              required: simulation.lifetime_required.round(2), surcharges: simulation.lifetime_surcharges.round(2))
    end

    def clock
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    # Every attribute, so that using one try undoes another.
    def settings_of(strategy, sources)
      RetirementPlan::TaxStrategies::BLANK.merge(strategy, "withdrawal_order" => sources == RetirementPlan::AccountPool::SOURCES ? [] : sources.map(&:to_s))
    end

    # Ruby's sort isn't stable, so the place breaks a tie: simpler ones come first.
    def best_of(tries)
      ranked = tries.uniq.each_with_index.sort_by do |one, place|
        [ one.lasts ? 0 : 1, one.lasts ? 0 : -one.depletion_year, -@direction * one.public_send(@figure), place ]
      end
      ranked.map(&:first).uniq { |one| [ one.lasts, one.net_estate.round, one.taxes.round, one.net_worth.round ] }
    end
end
