# One plan's years, account by account, under a given run of the markets.
#
# RetirementPlan::AccountPool#advance over the whole plan, in Float and on
# plain arrays: RetirementPlan::MonteCarlo asks for thousands of runs, and
# hashes and BigDecimal would make each several times slower. Everything that
# does not depend on the markets is worked out once.
#
# The months of a RetirementPlan::Stretch are worked out together while one
# account can pay for all of them, and one by one when it can't.
class RetirementPlan::AccountReplay
  # Half a cent, as in RetirementPlan::MonteCarlo#replay.
  SLACK = 0.005
  DUST = 1e-8

  # A stretch in amounts a month, but for `one_off` and `received`. `deposits` are
  # what goes into retirement accounts, by where they are. `required` is
  # the share of a year's opening balance each account has to give up a month, or
  # nil when none has to. `orders` are the accounts in the order they pay, with
  # what they hand over of each unit taken out, and `growth` what each grows by
  # over the stretch, and over a month, after its fee. `whole` marks a stretch
  # that is all its row covers, and otherwise `part` is how much of that it is.
  Months = Struct.new(:count, :need, :savings, :deposits, :one_off, :received, :required, :orders, :growth, :monthly_growth, :whole, :part, :exposures, keyword_init: true)

  def initialize(simulation, withdrawal_cut: 0)
    accounts = simulation.accounts
    pool, balances = accounts.pool.merged(accounts.balances)
    @index = pool.pots.each_with_index.to_h { |pot, i| [ pot.id, i ] }

    @opening = pool.pots.map { |pot| balances.fetch(pot.id).to_f }
    # What was paid into each, which a layered one hands over first.
    @paid_in = pool.pots.map { |pot| accounts.paid_in.fetch(pot.id, 0).to_f }
    @savings_to = @index.fetch(pool.savings_to)
    @targets = pool.targets.map { |id, amount| [ @index.fetch(id), amount.to_f ] }
    @placed = placed_among(accounts.pool, pool)
    @reinvested_to = @index.fetch(pool.reinvested_to)
    @layered = pool.pots.any?(&:layered)
    @steady = pool.pots.map(&:steady)
    # A year's growth and fee together.
    @gliding = pool.pots.any?(&:glide_path)
    @years = simulation.stretches.each_with_index.map do |stretches, n|
      stretches.map { |stretch| months_of(stretch, pool, simulation.first_year + n, stretches.sum(&:share).to_f) }
    end
    if withdrawal_cut.positive?
      @reduced = @years.each_with_index.map do |stretches, n|
        year = simulation.first_year + n
        next stretches if year <= simulation.retirement_year

        stretches.zip(simulation.stretches[n]).map do |months, stretch|
          need = simulation.reduced_withdrawal(year, stretch, withdrawal_cut) / months.count
          months.dup.tap { |copy| copy.need = need }
        end
      end
    end
  end

  # Whether the money lasts, and, when kept, the total at each year's end.
  # `market` is what the markets did to each year on top of the expected rate,
  # and `monthly_market` the same for a month of it.
  def call(market, monthly_market = monthly(market), keep_values: false)
    balances = @opening.dup
    paid_in = @paid_in.dup
    lasted = true
    values = [] if keep_values

    lost = false
    @years.each_with_index do |stretches, n|
      stretches = @reduced[n] if lost
      lost = portfolio_loss?(balances, stretches.first, market[n]) if @reduced
      opening = stretches.first.required && balances.dup
      stretches.each do |months|
        moved = months.whole ? market[n] : market[n]**months.part
        monthly_moved = months.whole ? monthly_market[n] : moved**(1.0 / months.count)
        next if pass(months, balances, paid_in, opening, moved, monthly_moved)

        lasted = false
        return [ false, nil ] unless keep_values
      end
      values << balances.sum if keep_values
    end

    [ lasted, values ]
  end

  private
    # Hold opening weights fixed to separate returns after fees from cash flows.
    # Growth and stock exposure are constant across a calendar year's stretches.
    def portfolio_loss?(balances, months, market)
      change = balances.each_index.sum do |i|
        growth = months.growth[i]**(1.0 / months.part)
        balances[i] * (growth * shock(i, months, market) - 1)
      end
      change < -DUST
    end

    # Where in the merged pool a deposit goes: with the accounts alike to its own.
    def placed_among(pool, merged)
      return ->(deposit) { @index.fetch(pool.deposit_to(deposit)) } if pool.equal?(merged)

      groups = merged.pots.to_h { |pot| [ pot.settings, @index.fetch(pot.id) ] }
      indexes = pool.pots.to_h { |pot| [ pot.id, groups.fetch(pot.settings) ] }
      ->(deposit) { indexes.fetch(pool.deposit_to(deposit)) }
    end

    def deposits_of(stretch, count)
      stretch.deposits.group_by { |deposit, _| @placed.call(deposit) }.map { |to, all| [ to, all.sum { |_, amount| amount.to_f } / count ] }
    end

    def months_of(stretch, pool, year, share)
      count = stretch.months
      divisors = pool.pots.map { |pot| pot.divisor_in(year) }
      growth = pool.pots.map do |pot|
        factor = [ 1 + pot.growth_in(year).to_f, 0.0 ].max * (1 - pot.fee_rate.to_f)
        factor**stretch.share.to_f
      end
      exposures = pool.pots.map { |pot| pot.glide_path&.in_year(year)&.stocks&.to_f } if @gliding
      Months.new(
        exposures: exposures, count: count, need: stretch.withdrawal.to_f / count, savings: stretch.savings.to_f / count, deposits: deposits_of(stretch, count),
        one_off: stretch.one_off.to_f, received: stretch.received.to_f,
        required: (divisors.map { |divisor| divisor ? stretch.share.to_f / divisor.to_f / count : 0.0 } if divisors.any?),
        orders: pool.draws_in(year, stretch.month).map { |draw| [ @index.fetch(draw.pot.id), draw.kept.to_f, draw.paid_in ] },
        growth: growth, monthly_growth: growth.map { |factor| factor**(1.0 / count) },
        whole: stretch.share.to_f == share, part: stretch.share.to_f / share
      )
    end

    def monthly(market)
      market.each_with_index.map { |moved, n| moved**(1.0 / @years[n].first.count) }
    end

    # One market draw per year. Only the stock share carries the log shock.
    def shock(i, months, factor)
      return 1.0 if @steady[i]

      weight = months.exposures&.fetch(i)
      weight ? factor**weight : factor
    end

    # Takes the balances through a stretch. False when it runs short.
    def pass(months, balances, paid_in, opening, moved, monthly_moved)
      met = true
      met = pay(months.one_off, months.orders, balances, paid_in) <= SLACK if months.one_off > 0
      receive(months.received, balances, paid_in) if months.received > 0
      return met if together(months, balances, paid_in, opening, moved, monthly_moved)

      short = 0.0
      left = months.count
      while left > 0
        short += month(months, balances, paid_in, opening, monthly_moved)
        left -= 1
        # The next account may be able to pay for all the months still to come.
        break if left > 1 && together(months, balances, paid_in, opening, monthly_moved**left, monthly_moved, left)
      end
      met && short <= SLACK
    end

    # All the months at once, when the same account can pay for every one.
    # False, with nothing changed, when none can. Written out in full because
    # it runs for every row of every market.
    def together(months, balances, paid_in, opening, moved, monthly_moved, count = months.count)
      if @targets.any? && months.savings > 0
        return false if months.need > 0 || months.required
        return false unless @targets.all? do |i, target|
          balances[i] >= target && months.monthly_growth[i] * shock(i, months, monthly_moved) >= 1
        end
      end
      return with_required(months, balances, paid_in, opening, moved, monthly_moved, count) if months.required

      need = months.need
      growth = months.growth
      monthly_growth = months.monthly_growth
      growth = monthly_growth.map { |factor| factor**count } if count != months.count
      payer = nil
      if need > 0
        payer, kept, from_paid_in = payer_in(months.orders, balances, paid_in)
        return false if payer.nil?

        taken = need / kept
        return false if from_paid_in && paid_in[payer] < taken * count

        grown = growth[payer]
        monthly = monthly_growth[payer]
        grown *= shock(payer, months, moved)
        monthly *= shock(payer, months, monthly_moved)
        rate = monthly - 1
        left = balances[payer] * grown - taken * monthly * (rate.abs < 1e-9 ? count : (grown - 1) / rate)
        return false if left < 0

        paid_in[payer] -= taken * count if from_paid_in
      end

      i = 0
      size = balances.size
      while i < size
        balances[i] *= growth[i] * shock(i, months, moved)
        i += 1
      end
      balances[payer] = left if payer
      balances[@savings_to] += months.savings * evenly(@savings_to, months, moved, monthly_moved, count) if months.savings > 0
      months.deposits.each { |to, saved| balances[to] += saved * evenly(to, months, moved, monthly_moved, count) }
      put_in(months, paid_in, count) if @layered
      true
    end

    # The same in a year when some accounts have to give up a share.
    def with_required(months, balances, paid_in, opening, moved, monthly_moved, count)
      outs = months.required.each_with_index.map { |share, i| opening[i] * share }
      need = months.need - outs.sum
      if need > 0
        payer, kept, from_paid_in = payer_in(months.orders, balances, paid_in)
        return false if payer.nil? || (from_paid_in && paid_in[payer] < need / kept * count)

        outs[payer] += need / kept
      end
      closing = outs.each_with_index.map do |out, i|
        left = balances[i] * growth_of(i, months, moved, count)
        next left unless out > 0

        left -= drawn(out, i, months, moved, monthly_moved, count)
        return false if left < 0

        left
      end

      balances.replace(closing)
      [ [ @savings_to, months.savings ], *months.deposits ].each { |i, saved| balances[i] += saved * evenly(i, months, moved, monthly_moved, count) if saved > 0 }
      balances[@reinvested_to] -= need * evenly(@reinvested_to, months, moved, monthly_moved, count) if need < 0
      paid_in[payer] -= need / kept * count if from_paid_in
      put_in(months, paid_in, count) if @layered
      true
    end

    # The first account in turn that has something to give.
    def payer_in(orders, balances, paid_in)
      n = 0
      while (order = orders[n])
        i, _, from_paid_in = order
        return order if balances[i] > DUST && (!from_paid_in || paid_in[i] > DUST)

        n += 1
      end
    end

    def growth_of(i, months, moved, count)
      growth = count == months.count ? months.growth[i] : months.monthly_growth[i]**count
      growth * shock(i, months, moved)
    end

    # What a unit put in as each month ends comes to by the last.
    def evenly(i, months, moved, monthly_moved, count)
      monthly = months.monthly_growth[i] * shock(i, months, monthly_moved)
      grown = monthly - 1
      grown.abs < 1e-9 ? count : (growth_of(i, months, moved, count) - 1) / grown
    end

    # What a sum taken out as each month starts, and so not grown, comes to.
    def drawn(taken, i, months, moved, monthly_moved, count)
      monthly = months.monthly_growth[i] * shock(i, months, monthly_moved)
      taken * monthly * evenly(i, months, moved, monthly_moved, count)
    end

    # One month, and what it runs short by.
    def month(months, balances, paid_in, opening, monthly_moved)
      need = months.need
      months.required&.each_with_index do |share, i|
        taken = [ opening[i] * share, balances[i] ].min
        balances[i] -= taken
        need -= taken
      end
      short = need > 0 ? pay(need, months.orders, balances, paid_in) : 0.0

      balances.each_index { |i| balances[i] *= months.monthly_growth[i] * shock(i, months, monthly_moved) }
      months.deposits.each do |to, saved|
        balances[to] += saved
        paid_in[to] += saved if @layered
      end
      balances[@reinvested_to] -= need if need < 0
      receive(months.savings, balances, paid_in) if months.savings > 0
      short
    end

    def receive(amount, balances, paid_in)
      RetirementPlan::SavingsPriorities.allocate(amount, balances, @targets, @savings_to) do |i, value|
        balances[i] += value
        paid_in[i] += value if @layered
      end
    end

    def put_in(months, paid_in, count)
      paid_in[@savings_to] += months.savings * count
      months.deposits.each { |to, saved| paid_in[to] += saved * count }
    end

    # Takes an amount from each account in turn, and says what is still needed.
    def pay(need, orders, balances, paid_in)
      orders.each do |i, kept, from_paid_in|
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
      need
    end
end
