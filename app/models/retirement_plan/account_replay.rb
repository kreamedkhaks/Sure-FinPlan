# One plan's years, account by account, under a given run of the markets.
#
# RetirementPlan::AccountPool#advance over the whole plan, in Float and on
# plain arrays: RetirementPlan::MonteCarlo asks for thousands of runs, and
# hashes and BigDecimal would make each several times slower. Everything that
# does not depend on the markets is worked out once.
class RetirementPlan::AccountReplay
  # Half a cent, as in RetirementPlan::MonteCarlo#replay.
  SLACK = 0.005

  def initialize(simulation)
    pool, balances = simulation.accounts.pool.merged(simulation.accounts.balances)
    index = pool.pots.each_with_index.to_h { |pot, i| [ pot.id, i ] }
    fraction = simulation.first_year_fraction.to_f

    @opening = pool.pots.map { |pot| balances.fetch(pot.id).to_f }
    @needs = simulation.yearly_flows.map { |_, withdrawal| withdrawal.to_f }
    @workplace = simulation.workplace_savings.map(&:to_f)
    @savings = simulation.yearly_flows.each_with_index.map { |(contribution, _), n| contribution.to_f - @workplace[n] }
    @savings_to = index.fetch(pool.savings_to)
    @workplace_to = index.fetch(pool.retirement_savings_to)
    @steady = pool.pots.map(&:steady)
    # A year's growth and fee together, for a whole year and for the first.
    @whole = pool.pots.map { |pot| [ 1 + pot.growth_rate.to_f, 0.0 ].max * (1 - pot.fee_rate.to_f) }
    @part = @whole.map { |factor| factor**fraction }
    # Each year's accounts in the order they pay, with what they hand over of
    # each unit taken out.
    @orders = @needs.each_index.map do |n|
      year = simulation.first_year + n
      pool.order_in(year).map { |pot| [ index.fetch(pot.id), 1 - pot.penalty_in(year).to_f ] }
    end
  end

  # Whether the money lasts, and, when kept, the total at each year's end.
  # `market` is what the markets did to each year on top of the expected rate.
  def call(market, keep_values: false)
    balances = @opening.dup
    count = balances.size
    lasted = true
    values = [] if keep_values
    n = 0

    while n < @needs.size
      need = @needs[n]
      if need > 0
        @orders[n].each do |i, kept|
          available = balances[i]
          next if available <= 0

          if available * kept <= need
            need -= available * kept
            balances[i] = 0.0
          else
            balances[i] = available - need / kept
            need = 0.0
            break
          end
        end
        if need > SLACK
          lasted = false
          return [ false, nil ] unless keep_values
        end
      end

      factors = n.zero? ? @part : @whole
      moved = market[n]
      i = 0
      while i < count
        balances[i] *= @steady[i] ? factors[i] : factors[i] * moved
        i += 1
      end
      balances[@savings_to] += @savings[n]
      balances[@workplace_to] += @workplace[n]
      values << balances.sum if keep_values
      n += 1
    end

    [ lasted, values ]
  end
end
