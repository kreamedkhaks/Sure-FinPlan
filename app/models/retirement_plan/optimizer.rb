# Searches for the way of using low-tax years, and the withdrawal order, that
# serve a plan's goal best.
#
# Every try is the whole plan simulated again, on the expected path, retiring
# when the plan does. A coarse search goes through brackets, tools and orders.
# The best few are then tried with an age to stop converting at and with a cap
# on each year. A plan that runs short never ranks above one that lasts.
class RetirementPlan::Optimizer
  # What a goal goes by, and whether more of it is better.
  GOALS = { "estate" => [ :net_estate, 1 ], "taxes" => [ :taxes, -1 ], "net_worth" => [ :net_worth, 1 ] }.freeze
  DEFAULT_GOAL = "estate".freeze

  BRACKETS = [ 10, 12, 22, 24, 32 ].freeze
  TOOLS = [ { "strategy_converts" => true }, { "strategy_shields" => true }, { "strategy_converts" => true, "strategy_shields" => true } ].freeze
  # Beside the plan's own: the usual one, pre-tax money early so that less of it
  # is left to be forced out, and tax-free money before investments.
  ORDERS = [
    RetirementPlan::AccountPool::SOURCES,
    %i[cash pretax crypto taxable health roth_paid_in tax_free],
    %i[cash roth_paid_in tax_free crypto taxable pretax health]
  ].freeze
  REFINED = 4
  STOP_AGES = [ 65, 70, 75 ].freeze
  YEARLY_CAPS = [ 25_000, 50_000 ].freeze

  # `settings` are the plan's attributes that make it so. Money is in today's.
  Try = Data.define(:settings, :lasts, :depletion_year, :net_estate, :taxes, :net_worth, :penalties) do
    def strategy?
      settings["strategy_bracket"].present?
    end
  end

  # @param balance_sheet [BalanceSheet] what the rest of the net worth is
  def initialize(plan, balance_sheet:, as_of:, goal: DEFAULT_GOAL)
    @plan = plan
    @balance_sheet = balance_sheet
    @as_of = as_of
    @figure, @direction = GOALS.fetch(goal)
  end

  # Whether there is anything to search: a plan that can be projected, with tax
  # by the brackets and an account to draw on.
  def possible?
    @plan.bracket_taxes? && outlook.simulation.present? && outlook.simulation.accounts.present?
  end

  # The plan as it is.
  def current
    @current ||= try(@plan.attributes.slice(*RetirementPlan::TaxStrategies::STRATEGY_ATTRIBUTES), @plan.withdrawal_sources)
  end

  # The same without its strategy; nil when it has none.
  def without_strategy
    @without_strategy ||= try({}, @plan.withdrawal_sources) if current.strategy?
  end

  # What is owned and owed beside the savings, which no strategy changes.
  def others
    @others ||= outlook.net_worth(balance_sheet: @balance_sheet).at_end.then do |row|
      { property: row.property, other: row.vehicles + row.other, debts: row.debts }
    end
  end

  # The best first, without those that come to the same as a simpler one.
  def ranked
    @ranked ||= begin
      coarse = best_of(orders.map { |order| try({}, order) } + BRACKETS.product(TOOLS, orders).map { |bracket, tools, order| try({ "strategy_bracket" => bracket, **tools }, order) })
      refined = coarse.select { |one| one.settings["strategy_converts"] }.first(REFINED).flat_map { |one| refinements(one) }
      best_of(coarse + refined)
    end
  end

  private
    def outlook
      @outlook ||= RetirementPlan::Outlook.new(@plan, as_of: @as_of)
    end

    def orders
      @orders ||= [ @plan.withdrawal_sources, *ORDERS ].uniq
    end

    def refinements(one)
      ages = STOP_AGES.select { |age| age > outlook.simulation.first_year - @plan.birth_year && age < @plan.end_age }
      changes = ages.map { |age| { "conversions_until_age" => age } } + YEARLY_CAPS.map { |cap| { "conversions_yearly_cap" => cap } }
      changes.map { |change| try(one.settings.except("withdrawal_order").merge(change), sources_of(one)) }
    end

    def sources_of(one)
      one.settings.fetch("withdrawal_order").map(&:to_sym).presence || RetirementPlan::AccountPool::SOURCES
    end

    def try(strategy, sources)
      simulation = @plan.simulation_trying(strategy, sources: sources, as_of: @as_of, retirement_year: outlook.simulation.retirement_year, retirement_on: outlook.simulation.retirement_on)
      untaxed = simulation.untaxed_at_end
      savings = [ simulation.rows.last.end_value_real, 0 ].max
      estate = RetirementPlan::Estate.new(terms: @plan.estate_terms, savings: savings, untaxed: untaxed.fetch(:income), gain: untaxed.fetch(:gain), **others)

      Try.new(settings: settings_of(strategy, sources), lasts: simulation.survives?, depletion_year: simulation.depletion_year, net_estate: estate.net.round(2),
              taxes: simulation.lifetime_taxes.round(2), net_worth: (estate.gross - estate.debts).round(2), penalties: simulation.lifetime_penalties.round(2))
    end

    # Every attribute, so that using one try undoes another.
    def settings_of(strategy, sources)
      blank = { "strategy_bracket" => nil, "strategy_converts" => false, "strategy_shields" => false, "conversions_from_age" => nil, "conversions_until_age" => nil,
                "conversions_yearly_cap" => nil }
      blank.merge(strategy, "withdrawal_order" => sources == RetirementPlan::AccountPool::SOURCES ? [] : sources.map(&:to_s))
    end

    # Ruby's sort isn't stable, so the place breaks a tie: simpler ones come first.
    def best_of(tries)
      ranked = tries.each_with_index.sort_by do |one, place|
        [ one.lasts ? 0 : 1, one.lasts ? 0 : -one.depletion_year, -@direction * one.public_send(@figure), place ]
      end
      ranked.map(&:first).uniq { |one| [ one.lasts, one.net_estate.round, one.taxes.round, one.net_worth.round ] }
    end
end
