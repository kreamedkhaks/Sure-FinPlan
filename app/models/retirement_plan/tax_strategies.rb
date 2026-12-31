# The RetirementPlan::TaxStrategy a plan follows, and what it would come to
# with another.
module RetirementPlan::TaxStrategies
  extend ActiveSupport::Concern

  STRATEGY_ATTRIBUTES = %w[strategy_bracket strategy_converts strategy_shields conversions_from_age conversions_until_age conversions_yearly_cap strategy_subsidy_limit strategy_surcharge_tier
                           strategy_gains_limit strategy_on].freeze
  # Those with a top to stay under.
  STRATEGY_BRACKETS = RetirementPlan::Taxes::Tables::FEDERAL[:single][:brackets].map(&:first)[..-2].freeze
  # Whose converted money goes to a Roth they don't have yet.
  NEW_ROTH = "new-roth-".freeze

  included do
    validates :strategy_bracket, inclusion: { in: STRATEGY_BRACKETS }, allow_nil: true
    validates :strategy_subsidy_limit, inclusion: { in: RetirementPlan::HealthCosts::SUBSIDY_LIMITS }, allow_nil: true
    validates :strategy_surcharge_tier, inclusion: { in: RetirementPlan::HealthCosts::SURCHARGE_TIERS }, allow_nil: true
    validates :conversions_from_age, :conversions_until_age, numericality: { only_integer: true, in: 0..120 }, allow_nil: true
    validates :conversions_until_age, comparison: { greater_than_or_equal_to: :conversions_from_age }, if: -> { conversions_from_age && conversions_until_age }
    validates :conversions_yearly_cap, numericality: { greater_than: 0 }, allow_nil: true
  end

  # Whether it has one set up, even one switched off.
  def strategy_set?
    strategy_bracket.present? && (strategy_converts? || strategy_shields?)
  end

  # Nil for a plan that follows none, has switched it off or doesn't work tax out by the brackets.
  def tax_strategy(as_of:)
    strategy_from(attributes.slice(*STRATEGY_ATTRIBUTES), as_of: as_of)
  end

  # The settings a strategy changes, as RetirementPlan::Optimizer::Try has them.
  def strategy_settings
    attributes.slice(*STRATEGY_ATTRIBUTES, "withdrawal_order")
  end

  # What a strategy is compared with. For a What If that is the draft, any other
  # change to it included, with the strategy of the plan it is of: a copy, not
  # to be saved. Otherwise the plan as it is.
  def with_saved_strategy
    return self unless what_if?

    self.class.find(id).tap { |draft| draft.assign_attributes(baseline.strategy_settings) }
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
      bracket, converts, shields, from_age, until_age, cap, subsidy_limit, surcharge_tier, gains_limit, on = attributes.values_at(*STRATEGY_ATTRIBUTES)
      return if on == false || bracket.nil? || !(converts || shields) || birth_year.nil? || !bracket_taxes?

      RetirementPlan::TaxStrategy.new(bracket: bracket, convert: converts || false, shield: shields || false, from_year: from_age && birth_year + from_age,
                                      until_year: until_age && birth_year + until_age, yearly_cap: cap, base_year: as_of.year, inflation_rate: inflation_rate,
                                      subsidy_limit: subsidy_limit, surcharge_tier: surcharge_tier, gains_limit: gains_limit || false)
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
                                             growth_rate: pot.growth_rate, fee_rate: pot.fee_rate, steady: pot.steady, penalty_rate: access.penalty_rate,
                                             **opening_of(access, pot.owner))
      end
    end
end
