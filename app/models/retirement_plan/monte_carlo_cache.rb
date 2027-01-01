# A plan's Monte Carlo result, cached under a digest of every input the run
# reads.
#
# The run is computed inline, on the planner's own lazy frame request, rather
# than in a background job, so the cache can be best-effort: a store that is
# per-process or null (as in development) just runs it again. The page around
# it renders without waiting.
class RetirementPlan::MonteCarloCache
  # Part of the key: raise it when the result's shape or the engine changes,
  # so a result cached by older code is not read back.
  VERSION = 25
  EXPIRES_IN = 1.day

  class << self
    # Nil, and nothing cached, when the plan has nothing to run.
    def fetch(plan, as_of:)
      Rails.cache.fetch(key(plan, as_of: as_of), expires_in: EXPIRES_IN, skip_nil: true) do
        result(plan, as_of: as_of)
      end
    end

    # The chance of success alone, one run of the thirty or so behind #fetch.
    # Nil as there.
    def success_rate(plan, as_of:)
      key = key(plan, as_of: as_of)
      found = Rails.cache.read(key)
      return found[:success_rate] if found

      Rails.cache.fetch("#{key}/success_rate", expires_in: EXPIRES_IN, skip_nil: true) do
        plan.monte_carlo(as_of: as_of)&.success_rate
      end
    end

    # The middle half of the simulated markets: each year end's 25th and 75th
    # percentile, in today's money. Cached apart from #fetch, as the chart
    # asks for it and the chance of success does not.
    def range(plan, as_of:)
      Rails.cache.fetch("#{key(plan, as_of: as_of)}/range", expires_in: EXPIRES_IN, skip_nil: true) do
        percentiles = plan.monte_carlo(as_of: as_of)&.percentiles
        percentiles && { low: percentiles[25], high: percentiles[75] }
      end
    end

    # RetirementPlan#monte_carlo_result without the percentile paths, which
    # cost a further full run: see #range.
    def result(plan, as_of:)
      run = plan.monte_carlo(as_of: as_of)
      return nil if run.nil?

      {
        as_of: as_of, retirement_year: run.retirement_year, success_rate: run.success_rate,
        stress_success_rate: run.stress_success_rate,
        confident_year: (run.confident_year(plan.success_target) if plan.mode == "fire"),
        heatmap: run.heatmap, expected_annual_return: run.expected_annual_return, savings_rate: run.savings_rate
      }
    end

    # Every input the run reads, so a changed setting, stream, balance or
    # spending figure is a new key. Streams enter as the run reads them,
    # converted at `as_of`'s stored rate, so a rate revised in place, or one
    # arriving for a stream left out, changes the key, and a rate for a pair
    # no stream uses does not.
    def key(plan, as_of:)
      projection = plan.projection(as_of: as_of)
      fingerprint = {
        withdrawal_cut: plan.withdrawal_cut, paths: RetirementPlan::MONTE_CARLO_PATHS, seed: plan.monte_carlo_seed, as_of: as_of.iso8601,
        settings: plan.attributes.slice(*%w[mode retirement_date birth_year end_age expected_annual_return inflation_rate
                                            savings_rate safe_withdrawal_rate return_volatility success_target
                                            pay_growth_rate part_time_share part_time_from part_time_to own_income
                                            tax_by_bracket tax_joint tax_state tax_place tax_local_rate insurance_household_size partner_birth_year birth_month partner_birth_month]),
        moves: plan.tax_moves.transform_values(&:to_h),
        income: projection.annual_income, expenses: projection.annual_expenses, living_costs: projection.annual_living_costs,
        milestones: plan.milestone_inputs(as_of: as_of).then { |inputs|
          [ inputs[:milestones].map { |m| [ m.id, m.criteria.map(&:to_h) ] }, wealth_read(inputs[:wealth], plan, as_of), accounts_read(inputs[:account_detail]) ]
        },
        repayments: plan.loan_repayments(as_of: as_of).map(&:to_h).sort_by(&:to_json),
        funding: projection.current_assets,
        limits: plan.contribution_limits.to_h,
        accounts: accounts_read(plan.simulated_accounts(as_of: as_of)),
        purchases: plan.purchases.map { |purchase| purchase.schedule.to_h }.sort_by(&:to_json),
        streams: plan.converted_streams(as_of: as_of).map { |line| line.to_h.except(:id, :purchase).merge(contributions: line.contributions.map(&:to_h)) }.sort_by(&:to_json)
      }
      "retirement_plan/monte_carlo/v#{VERSION}/#{Digest::SHA256.hexdigest(fingerprint.to_json)}"
    end

    private
      # At each year's end, as every setting and balance behind it moves those.
      def wealth_read(wealth, plan, as_of)
        return if wealth.nil?

        ends = (as_of.year..plan.birth_year + plan.end_age).map { |year| RetirementPlan::Timeline.month_at(year, 12) }
        [ :today, *ends ].map { |month| [ wealth.other[month], wealth.debts[month] ] }
      end

      def accounts_read(accounts)
        [ accounts.pool.pots.map(&:to_h), accounts.balances, accounts.paid_in, accounts.pool.targets, accounts.pool.savings_to, accounts.pool.retirement_savings_to, accounts.pool.reinvested_to, accounts.pool.sources, accounts.strategy.to_h ] if accounts
      end
  end
end
