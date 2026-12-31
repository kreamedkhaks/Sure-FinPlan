# What a RetirementPlan::Optimizer found, cached under a digest of every input
# its search reads, as RetirementPlan::MonteCarloCache does.
class RetirementPlan::OptimizerCache
  # Part of the key: raise it when what is searched, or the engine, changes.
  VERSION = 3
  SHOWN = 5

  # `current` is the plan as it is, `without` the same without its strategy,
  # nil when it has none, `best` the first few RetirementPlan::Optimizer::Trys,
  # and `idle` the RetirementPlan::Optimizer::Idle the first of them gains by.
  Results = Data.define(:current, :without, :best, :idle)

  class << self
    # Nil, and nothing cached, when there is nothing to search.
    def fetch(plan, goal:, balance_sheet:, as_of:)
      optimizer = RetirementPlan::Optimizer.new(plan, goal: goal, balance_sheet: balance_sheet, as_of: as_of)
      return unless optimizer.possible?

      Rails.cache.fetch(key(plan, optimizer, goal, as_of), expires_in: RetirementPlan::MonteCarloCache::EXPIRES_IN) do
        Results.new(current: optimizer.current, without: optimizer.without_strategy, best: optimizer.ranked.first(SHOWN), idle: optimizer.idle)
      end
    end

    private
      def key(plan, optimizer, goal, as_of)
        read = [ RetirementPlan::MonteCarloCache.key(plan, as_of: as_of), goal, plan.estate_terms.to_h, plan.withdrawal_order, optimizer.others,
                 plan.attributes.slice(*RetirementPlan::TaxStrategies::STRATEGY_ATTRIBUTES) ]
        "retirement_plan/optimizer/v#{VERSION}/#{Digest::SHA256.hexdigest(read.to_json)}"
      end
  end
end
