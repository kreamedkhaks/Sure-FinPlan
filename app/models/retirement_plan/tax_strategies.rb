# The RetirementPlan::TaxStrategy a plan follows, and what it would come to
# with another.
module RetirementPlan::TaxStrategies
  extend ActiveSupport::Concern

  include RetirementPlan::StrategyWindows

  # What the income a strategy fills up to goes by, and the attribute that says
  # how high it is. The others of these attributes are further limits.
  TARGETS = { "bracket" => "strategy_bracket", "surcharge" => "strategy_surcharge_tier", "subsidy" => "strategy_subsidy_limit", "income" => "strategy_income_target" }.freeze
  # What it does up to there: see RetirementPlan::TaxStrategy. Each with what the
  # attributes of its own settings start with.
  MODULE_PREFIXES = { "converts" => "conversions", "shields" => "shields", "harvests" => "harvests" }.freeze
  MODULES = MODULE_PREFIXES.keys.freeze
  # The settings of a strategy, as they are without one.
  BLANK = {
    "strategy_on" => true, "strategy_target" => "bracket", "strategy_bracket" => nil, "strategy_income_target" => nil,
    "strategy_gains_limit" => nil, "strategy_avoids_niit" => false, "strategy_surcharge_tier" => nil, "strategy_subsidy_limit" => nil,
    "strategy_converts" => false, "strategy_shields" => false, "strategy_harvests" => false,
    "strategy_from_age" => nil, "strategy_until_age" => nil,
    "conversions_from_age" => nil, "conversions_until_age" => nil, "conversions_yearly_cap" => nil,
    "shields_from_age" => nil, "shields_until_age" => nil,
    "harvests_from_age" => nil, "harvests_until_age" => nil, "harvests_yearly_cap" => nil, "harvests_gains_limit" => nil,
    # Which accounts these two draw on, by id; none for all of them.
    "conversions_account_ids" => [].freeze, "harvests_account_ids" => [].freeze,
    # What its ends follow in place of an age: see RetirementPlan::StrategyWindows.
    "strategy_anchors" => {}.freeze
  }.freeze
  STRATEGY_ATTRIBUTES = BLANK.keys.freeze
  ACCOUNT_LISTS = %w[conversions_account_ids harvests_account_ids].freeze
  # What a form sends, its lists aside.
  FORM_FIELDS = (STRATEGY_ATTRIBUTES - ACCOUNT_LISTS - %w[strategy_anchors] + RetirementPlan::StrategyWindows::FIELDS).freeze
  AGE_RANGES = RetirementPlan::StrategyWindows::PREFIXES.map { |prefix| %W[#{prefix}_from_age #{prefix}_until_age] }.freeze
  OLDEST = 120
  # Those with a top to stay under.
  STRATEGY_BRACKETS = RetirementPlan::Taxes::Tables::FEDERAL[:single][:brackets].map(&:first)[..-2].freeze
  GAINS_BRACKETS = RetirementPlan::Taxes::Tables::FEDERAL[:single][:gains].map(&:first)[..-2].freeze
  # Whose converted money goes to a Roth they don't have yet.
  NEW_ROTH = "new-roth-".freeze

  included do
    normalizes(*ACCOUNT_LISTS, with: ->(ids) { ids.compact.uniq.sort })

    validates :strategy_target, inclusion: { in: TARGETS.keys }
    validates :strategy_bracket, inclusion: { in: STRATEGY_BRACKETS }, allow_nil: true
    validates :strategy_gains_limit, :harvests_gains_limit, inclusion: { in: GAINS_BRACKETS }, allow_nil: true
    validates :strategy_subsidy_limit, inclusion: { in: RetirementPlan::HealthCosts::SUBSIDY_LIMITS }, allow_nil: true
    validates :strategy_surcharge_tier, inclusion: { in: RetirementPlan::HealthCosts::SURCHARGE_TIERS }, allow_nil: true
    validates :strategy_income_target, :conversions_yearly_cap, :harvests_yearly_cap, numericality: { greater_than: 0 }, allow_nil: true
    validates(*AGE_RANGES.flatten, numericality: { only_integer: true, in: 0..OLDEST }, allow_nil: true)
    AGE_RANGES.each do |from, to|
      validates to, comparison: { greater_than_or_equal_to: from.to_sym }, if: -> { self[from] && self[to] }
    end
  end

  # Whether settings are of a strategy, switched on or not: a target, and
  # something to do up to it.
  def self.set_up?(settings)
    settings[TARGETS.fetch(settings["strategy_target"] || "bracket")].present? && MODULES.any? { |one| settings["strategy_#{one}"] }
  end

  # And whether a plan with them follows it.
  def self.follows?(settings)
    settings.fetch("strategy_on", true) && set_up?(settings)
  end

  def tax_strategy_set_up?
    RetirementPlan::TaxStrategies.set_up?(attributes)
  end

  def tax_strategy?
    RetirementPlan::TaxStrategies.follows?(attributes)
  end

  # Nil for a plan that follows none, has switched it off or doesn't work tax out by the brackets.
  def tax_strategy(as_of:)
    strategy_from(attributes.slice(*STRATEGY_ATTRIBUTES), as_of: as_of)
  end

  # The settings a strategy changes, as RetirementPlan::Optimizer::Try has them.
  def strategy_settings
    attributes.slice(*STRATEGY_ATTRIBUTES, "withdrawal_order")
  end

  # The same plan with its strategy switched off: a copy, not to be saved.
  def without_strategy
    self.class.find(id).tap { |copy| copy.strategy_on = false }
  end

  # The same without one of its MODULES.
  def without_strategy_module(one)
    self.class.find(id).tap { |copy| copy["strategy_#{one}"] = false }
  end

  # The accounts a module can draw on, in the plan's order. Withdrawal shielding
  # has none of its own.
  def strategy_source_accounts(one, as_of:)
    pool = account_pool(as_of: as_of)&.pool
    pots = { "converts" => pool&.pretax, "harvests" => pool&.harvestable }.fetch(one, nil) || []
    user.family.accounts.where(id: pots.map(&:id)).in_order_of(:id, pots.map(&:id)).to_a
  end

  # What a strategy is compared with. For a What If that is the draft, any other
  # change to it included, with the strategy of the plan it is of: a copy, not
  # to be saved. Otherwise the plan as it is.
  def with_saved_strategy(as_of:)
    return self unless what_if?

    self.class.find(id).tap { |draft| draft.assign_attributes(saved_strategy_settings(as_of: as_of)) }
  end

  # The plan's simulation with other STRATEGY_ATTRIBUTES and withdrawal order,
  # without saving them, and with money that has to come out but isn't spent in
  # another account than usual, if given. The rest is worked out once for all
  # that are tried.
  def simulation_trying(strategy_attributes, sources:, as_of:, retirement_year:, retirement_on:, reinvested_to: nil)
    @inputs_to_try ||= {}
    inputs = @inputs_to_try[as_of] ||= simulation_inputs(as_of: as_of).merge(accounts: build_account_pool(as_of, converts: true))
    accounts = inputs.fetch(:accounts)
    pool = accounts.pool.with_sources(sources)
    pool = pool.with_reinvested_to(reinvested_to) if reinvested_to
    accounts = accounts.with(pool: pool, strategy: strategy_from(strategy_attributes, as_of: as_of))
    detail = { account_detail: accounts } if inputs[:account_detail]

    RetirementPlan::Timeline.simulate(**inputs, accounts: accounts, **detail.to_h, retirement_year: retirement_year, retirement_on: retirement_on)
  end

  private
    def strategy_from(attributes, as_of:)
      return if !RetirementPlan::TaxStrategies.follows?(attributes) || birth_year.nil? || !bracket_taxes?

      settings = BLANK.merge(attributes)
      RetirementPlan::TaxStrategy.new(
        target: settings["strategy_target"].to_sym, bracket: settings["strategy_bracket"], income_target: settings["strategy_income_target"],
        surcharge_tier: settings["strategy_surcharge_tier"], subsidy_limit: settings["strategy_subsidy_limit"],
        gains_bracket: settings["strategy_gains_limit"], avoid_investment_tax: settings["strategy_avoids_niit"],
        convert: settings["strategy_converts"], shield: settings["strategy_shields"], harvest: settings["strategy_harvests"],
        years: years_between(settings, "strategy"), converting: years_between(settings, "conversions"), shielding: years_between(settings, "shields"),
        harvesting: years_between(settings, "harvests"), conversion_cap: settings["conversions_yearly_cap"], harvest_cap: settings["harvests_yearly_cap"],
        harvest_gains_bracket: settings["harvests_gains_limit"],
        converting_from: settings["conversions_account_ids"], harvesting_from: settings["harvests_account_ids"],
        base_year: as_of.year, inflation_rate: inflation_rate, links: strategy_links(settings)
      )
    end

    def years_between(settings, prefix)
      from, to = settings.values_at("#{prefix}_from_age", "#{prefix}_until_age")
      (from && birth_year + from)..(to && birth_year + to)
    end

    # An empty Roth for everyone with money to convert and none of their own to
    # put it in, growing as that money does.
    def roths_to_open(pots)
      pots.select { |pot| pot.source == :pretax && pot.tax == :deferred }.uniq(&:owner)
          .reject { |pot| pots.any? { |one| one.kind == :retirement && one.tax == :free && one.owner == pot.owner } }
          .map do |pot|
        access = RetirementPlan::AccountSuggestion::Access.new(kind: "penalty", age: RetirementPlan::AccountSuggestion::RETIREMENT_ACCESS_AGE,
                                                               penalty_rate: RetirementPlan::AccountSuggestion::RETIREMENT_PENALTY)
        RetirementPlan::AccountPool::Pot.new(id: "#{NEW_ROTH}#{pot.owner}", kind: :retirement, source: :tax_free, tax: :free, layered: true, owner: pot.owner,
                                             growth_rate: pot.growth_rate, glide_path: pot.glide_path, fee_rate: pot.fee_rate, steady: pot.steady, penalty_rate: access.penalty_rate,
                                             **opening_of(access, pot.owner))
      end
    end
end
