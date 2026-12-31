# One year of a RetirementPlan::AccountPool, stretch by stretch.
#
# While the accounts that pay stay the same, any number of months are worked
# out at once. When one is about to run out, the months up to then are, and the
# month it happens in is on its own.
class RetirementPlan::AccountPool::Walk
  # Balances are kept to this many places, so that their digits don't pile up
  # over a plan's many months, and figures are given to PLACES.
  KEPT_PLACES = 16
  PLACES = 10
  # Less than this is an account that is empty but for rounding.
  DUST = BigDecimal("0.00000001")

  # What a month takes: `outs` is what leaves each account, `layers` what of
  # the paid-in money, `early` what is the growth of a layered account that
  # hasn't opened, `limited` what of the allowance, and `last` whether nothing
  # ran out paying for it.
  Month = Data.define(:outs, :layers, :early, :penalties, :short, :spare, :last, :limited)

  # @param required [Hash] what has to come out over the `share` of the year walked
  # @param allowance as RetirementPlan::AccountPool#advance has it, what has to
  #   come out included
  def initialize(pool, balances, paid_in, year:, required:, share:, allowance: nil)
    @pool = pool
    @year = year
    @required = required
    @share = share
    @allowance = [ allowance.to_d - required.values.sum, 0 ].max if allowance
    @share_left = share
    @balances = balances.transform_values(&:to_d)
    @paid_in = pool.pots.select(&:layered).to_h { |pot| [ pot.id, paid_in.fetch(pot.id, 0) ] }
    @withdrawals = {}
    @penalties = {}
    @early_growth = {}
    @growth = pool.pots.to_h { |pot| [ pot.id, 0 ] }
    @fees = @growth.dup
    @shortfall = 0
    @saved = Hash.new(0)
    @reinvested = 0
  end

  def through(stretch)
    pay_one_off(stretch.one_off, stretch.month) if stretch.one_off.positive?
    receive(stretch.received) if stretch.received.positive?

    months = stretch.months
    left = months
    allowance = @allowance && @allowance * stretch.share / @share_left / months
    while left.positive?
      month = month_of(stretch.withdrawal.zero? ? 0 : stretch.withdrawal / months, required_a_month(stretch), stretch.month, allowance: allowance)
      # Once all targets are full and cannot shrink, the remaining deposits
      # can grow together in the remainder account.
      batch = month.last && (@pool.targets.empty? || stretch.savings.zero? || targets_stay_full?(month))
      count = batch ? left.downto(2).find { |n| lasts?(month, stretch, n) } || 1 : 1
      move(month, stretch, count)
      left -= count
      @allowance -= month.limited * count if @allowance
    end
    @share_left -= stretch.share
  end

  attr_reader :saved

  def balances = rounded(@balances)
  def withdrawals = rounded(@withdrawals)
  def penalties = rounded(@penalties)
  def early_growth = rounded(@early_growth)
  def growth = rounded(@growth)
  def fees = rounded(@fees)
  def paid_in = rounded(@paid_in)
  def reinvested = round(@reinvested)

  def shortfall
    @shortfall < RetirementPlan::Stretch::SLACK ? 0 : round(@shortfall)
  end

  private
    def pay_one_off(amount, month)
      payment = month_of(amount, {}, month, allowance: @allowance)
      @allowance -= payment.limited if @allowance
      payment.outs.each { |id, out| @balances[id] -= out }
      note(payment, 1)
    end

    def targets_stay_full?(month)
      @pool.targets.all? do |id, target|
        account = pot(id)
        month.outs.fetch(id, 0).zero? && @balances.fetch(id) >= target &&
          (1 + account.growth_in(@year)) * (1 - account.fee_rate) >= 1
      end
    end

    def receive(amount)
      RetirementPlan::SavingsPriorities.allocate(amount, @balances, @pool.targets, @pool.savings_to) do |id, value|
        @balances[id] += value
        @saved[id] += value
        @paid_in[id] += value if @paid_in.key?(id)
      end
    end

    def required_a_month(stretch)
      @required.transform_values { |amount| amount * stretch.share / @share / stretch.months }
    end

    # Takes what a month needs from each account in turn, after what has to
    # come out. One with a penalty gives up more than it hands over.
    def month_of(needed, required, month, allowance: nil)
      outs = required.to_h { |id, amount| [ id, [ amount, @balances.fetch(id) ].min ] }
      layers = {}
      early = {}
      penalties = {}
      last = true
      limited = 0
      covered = outs.values.sum
      spare = [ covered - needed, 0 ].max
      needed = [ needed - covered, 0 ].max

      (allowance ? @pool.shielded_draws_in(@year, month) : @pool.draws_in(@year, month)).each do |draw|
        break unless needed.positive?

        id = draw.pot.id
        available = @balances.fetch(id) - outs.fetch(id, 0)
        available = [ available, @paid_in.fetch(id) - layers.fetch(id, 0) ].min if draw.paid_in
        held_back = draw.limited && available > allowance - limited
        available = allowance - limited if held_back
        next unless available > DUST

        # Decided on what the account can hand over, so that emptying it
        # leaves nothing behind and nothing still needed.
        if available * draw.kept <= needed
          taken = available
          needed -= available * draw.kept
          last = false unless held_back
        else
          taken = needed / draw.kept
          needed = 0
        end
        outs[id] = outs.fetch(id, 0) + taken
        limited += taken if draw.limited
        layers[id] = layers.fetch(id, 0) + taken if draw.paid_in
        early[id] = taken if !draw.paid_in && draw.pot.layered_in?(@year, month)
        penalties[id] = penalties.fetch(id, 0) + taken * (1 - draw.kept)
      end

      Month.new(outs:, layers:, early:, penalties:, short: needed, spare:, last:, limited:)
    end

    # Whether the accounts can pay for `count` months like this one.
    def lasts?(month, stretch, count)
      month.outs.all? { |id, out| closing(pot(id), stretch, count, out: out * count) >= 0 } &&
        month.layers.all? { |id, out| @paid_in.fetch(id) >= out * count }
    end

    def move(month, stretch, count)
      saved = Hash.new(0)
      surplus = stretch.savings * count / stretch.months
      if @pool.targets.empty? || count > 1
        saved[@pool.savings_to] += surplus
        @saved[@pool.savings_to] += surplus
      end
      stretch.deposits.each { |deposit, amount| saved[@pool.deposit_to(deposit)] += amount * count / stretch.months }
      back = { @pool.reinvested_to => month.spare * count }

      @balances = @pool.pots.to_h do |pot|
        out = month.outs.fetch(pot.id, 0) * count
        put_in = saved.fetch(pot.id, 0) + back.fetch(pot.id, 0)
        [ pot.id, grow(pot, stretch, count, out:, put_in:) ]
      end
      note(month, count)
      receive(surplus) if count == 1 && surplus.positive? && @pool.targets.any?
      saved.each { |id, amount| @paid_in[id] += amount if @paid_in.key?(id) }
    end

    def closing(pot, stretch, count, out:, put_in: 0)
      kept, taken, added = factors(pot, stretch, count)
      @balances.fetch(pot.id) * kept - out * taken + put_in * added
    end

    # What a pot holds after `count` months, its growth and fees noted.
    def grow(pot, stretch, count, out:, put_in:)
      opening = @balances.fetch(pot.id)
      left = [ closing(pot, stretch, count, out:, put_in:).round(KEPT_PLACES), 0 ].max
      grown = left - opening + out - put_in
      fee = pot.fee_rate.zero? ? 0 : fee_on(pot, stretch, count, opening, grown, out:, put_in:)
      @fees[pot.id] += fee
      @growth[pot.id] += grown + fee
      left
    end

    # `grown` is what the months added after the fee: their growth on what was
    # left in each of them, which gives the sum the fee is a share of.
    def fee_on(pot, stretch, count, opening, grown, out:, put_in:)
      *, growth, kept = factors(pot, stretch, count)
      gain = growth * kept - 1
      held = gain.abs < 1e-9 ? opening * count - out * (count + 1) / 2 + put_in * (count - 1) / 2 : grown / gain
      held * growth * (1 - kept)
    end

    def factors(pot, stretch, count)
      @pool.factors_for(pot, count == stretch.months ? stretch.share : stretch.share * count / stretch.months, count, year: @year)
    end

    def note(month, count)
      month.outs.each do |id, out|
        @withdrawals[id] = @withdrawals.fetch(id, 0) + out * count
        @paid_in[id] = [ @paid_in[id] - out * count, 0 ].max if @paid_in.key?(id)
      end
      month.penalties.each { |id, penalty| @penalties[id] = @penalties.fetch(id, 0) + penalty * count }
      month.early.each { |id, taken| @early_growth[id] = @early_growth.fetch(id, 0) + taken * count }
      @shortfall += month.short * count
      @reinvested += month.spare * count
    end

    def pot(id)
      (@pots ||= @pool.pots.index_by(&:id)).fetch(id)
    end

    def rounded(amounts)
      amounts.transform_values { |amount| round(amount) }
    end

    def round(amount)
      amount.to_d.round(PLACES)
    end
end
