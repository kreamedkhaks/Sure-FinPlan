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
    accounts = simulation.accounts
    pool, balances = accounts.pool.merged(accounts.balances)
    index = pool.pots.each_with_index.to_h { |pot, i| [ pot.id, i ] }
    fraction = simulation.first_year_fraction.to_f

    @opening = pool.pots.map { |pot| balances.fetch(pot.id).to_f }
    @needs = simulation.yearly_flows.map { |_, withdrawal| withdrawal.to_f }
    @workplace = simulation.workplace_savings.map(&:to_f)
    @savings = simulation.yearly_flows.each_with_index.map { |(contribution, _), n| contribution.to_f - @workplace[n] }
    # What was paid into each, which a layered one hands over first.
    @paid_in = pool.pots.map { |pot| accounts.paid_in.fetch(pot.id, 0).to_f }
    @savings_to = index.fetch(pool.savings_to)
    @workplace_to = index.fetch(pool.retirement_savings_to)
    @reinvested_to = index.fetch(pool.reinvested_to)
    # The share of each account that has to come out in a year, for those with one.
    @required = @needs.each_index.map do |n|
      pool.pots.each_with_index.filter_map do |pot, i|
        divisor = pot.divisor_in(simulation.first_year + n)
        [ i, (n.zero? ? fraction : 1) / divisor.to_f ] if divisor
      end
    end
    @steady = pool.pots.map(&:steady)
    # A year's growth and fee together, for a whole year and for the first.
    @whole = pool.pots.map { |pot| [ 1 + pot.growth_rate.to_f, 0.0 ].max * (1 - pot.fee_rate.to_f) }
    @part = @whole.map { |factor| factor**fraction }
    # Each year's accounts in the order they pay, with what they hand over of
    # each unit taken out.
    @orders = @needs.each_index.map do |n|
      year = simulation.first_year + n
      pool.draws_in(year).map { |draw| [ index.fetch(draw.pot.id), draw.kept.to_f, draw.paid_in ] }
    end
  end

  # Whether the money lasts, and, when kept, the total at each year's end.
  # `market` is what the markets did to each year on top of the expected rate.
  def call(market, keep_values: false)
    balances = @opening.dup
    paid_in = @paid_in.dup
    count = balances.size
    lasted = true
    values = [] if keep_values
    n = 0

    while n < @needs.size
      need = @needs[n]
      @required[n].each do |i, share|
        taken = balances[i] * share
        balances[i] -= taken
        need -= taken
      end
      reinvested = need < 0 ? -need : 0.0
      if need > 0
        @orders[n].each do |i, kept, from_paid_in|
          available = balances[i]
          available = paid_in[i] if from_paid_in && paid_in[i] < available
          next if available <= 0

          emptied = available * kept <= need
          taken = emptied ? available : need / kept
          balances[i] -= taken
          paid_in[i] -= taken if from_paid_in
          need = emptied ? need - available * kept : 0.0
          break unless emptied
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
      balances[@reinvested_to] += reinvested
      paid_in[@savings_to] += @savings[n]
      paid_in[@workplace_to] += @workplace[n]
      values << balances.sum if keep_values
      n += 1
    end

    [ lasted, values ]
  end
end
