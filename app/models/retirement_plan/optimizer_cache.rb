# Runs a RetirementPlan::Optimizer a few seconds at a time, a request each, and
# keeps what it finds under a digest of every input its search reads, as
# RetirementPlan::MonteCarloCache does.
#
# Without a background job there is nothing to be running for a search to end.
# Closing the page only pauses one.
class RetirementPlan::OptimizerCache
  # Part of the key: raise it when what is searched, or the engine, changes.
  VERSION = 10
  SHOWN = 5
  # How long one request searches for.
  SECONDS = 3
  # Tries are only of use while a plan stays as it is.
  TRIES_EXPIRE_IN = 1.hour

  # `without` is the plan without a strategy, `best` the first few
  # RetirementPlan::Optimizer::Trys that beat it, `count` how many were tried,
  # and `idle` the RetirementPlan::Optimizer::Idle the first of them gains by.
  # Only `count` is there, the rest nil, before it is done.
  Results = Data.define(:done, :count, :without, :best, :idle) do
    def initialize(done:, count:, without: nil, best: [], idle: nil)
      super
    end
  end

  class << self
    # Goes on with the search, or gives what it found. Nil when there is nothing
    # to search.
    def advance(plan, goal:, depth:, balance_sheet:, as_of:, seconds: SECONDS)
      inputs = { balance_sheet: balance_sheet, as_of: as_of, goal: goal, depth: depth }
      optimizer = RetirementPlan::Optimizer.new(plan, **inputs)
      return unless optimizer.possible?

      digest = digest_of(plan, optimizer, as_of)
      found = store.read("#{digest}/#{goal}/#{depth}")
      return found if found

      optimizer = RetirementPlan::Optimizer.new(plan, **inputs, tried: store.read("#{digest}/tried") || {})
      done = optimizer.advance(seconds: seconds)
      store.write("#{digest}/tried", optimizer.tried, expires_in: TRIES_EXPIRE_IN)
      return Results.new(done: false, count: optimizer.tried.size) unless done

      results_of(optimizer).tap { |results| store.write("#{digest}/#{goal}/#{depth}", results, expires_in: RetirementPlan::MonteCarloCache::EXPIRES_IN) }
    end

    private
      def results_of(optimizer)
        best = optimizer.ranked.select { |one| one.strategy? && optimizer.better?(one) }.first(SHOWN)
        Results.new(done: true, count: optimizer.tried.size, without: optimizer.without_strategy, best: best, idle: (optimizer.idle if best.any?))
      end

      # A search has to find its tries again, so one that keeps nothing, as in
      # development, won't do.
      def store
        return Rails.cache unless Rails.cache.is_a?(ActiveSupport::Cache::NullStore)

        @store ||= ActiveSupport::Cache::MemoryStore.new
      end

      def digest_of(plan, optimizer, as_of)
        read = [ RetirementPlan::MonteCarloCache.key(plan, as_of: as_of), plan.estate_terms.to_h, plan.withdrawal_order, optimizer.others ]
        "retirement_plan/optimizer/v#{VERSION}/#{Digest::SHA256.hexdigest(read.to_json)}"
      end
  end
end
