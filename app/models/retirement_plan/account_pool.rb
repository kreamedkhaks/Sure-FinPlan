# The accounts that fund a plan, each with its own growth, fee and access, and
# what one year does to them.
#
# Pure, like RetirementPlan::Simulation, and it keeps no balances: a year
# takes the opening ones and returns the closing ones, so many simulated
# markets can share a pool. Works in BigDecimal or Float, whichever the
# balances and rates are in.
#
# Within a year, as in the Simulation, withdrawals come out first, what is left
# grows, and savings go in last. The yearly fee is taken from the grown
# balance, before savings. With every account on one rate, without fees or
# limits on access, the total is the Simulation's.
#
# What was paid into a `layered` account, a Roth, comes out before its growth
# and without a penalty. How much of that is left is handed in and out as
# `paid_in`, beside the balances.
#
# An account with a `required_born` has to give up a share each year from an
# age: see RetirementPlan::RequiredWithdrawals. That comes out before anything
# else and pays for what the year needs. What is left of it goes back in with
# the year's savings, to an account that isn't for retirement.
class RetirementPlan::AccountPool
  # What a withdrawal draws on first. Accounts of one kind go in the order
  # given.
  KINDS = %i[cash crypto taxable retirement].freeze

  # `access_year` is the first year the money is free to take out, nil when it
  # always is. Before it, a withdrawal loses `penalty_rate` of what comes out,
  # or cannot be made at all when the account is `locked`. A `steady` account
  # does not move with the markets.
  #
  # `tax` is how a withdrawal is taxed: :taxable on its gains, :deferred as
  # income, :free not at all, or nil when the plan does not work tax out.
  # `basis_share` is the part of a taxable balance that is not a gain, and
  # `owner` whose it is: :you, :partner or :both. `required_born` is the year of
  # birth its required withdrawals go by, nil without any. `interest_rate` and
  # `dividend_rate` are the parts of its growth that are taxed each year.
  Pot = Data.define(:id, :kind, :growth_rate, :fee_rate, :access_year, :penalty_rate, :locked, :steady, :tax, :basis_share, :layered, :owner,
                    :required_born, :interest_rate, :dividend_rate) do
    def initialize(id:, kind:, growth_rate:, fee_rate: 0, access_year: nil, penalty_rate: 0, locked: false, steady: false, tax: nil, basis_share: 1, layered: false, owner: :both,
                   required_born: nil, interest_rate: 0, dividend_rate: 0)
      raise ArgumentError, "unknown kind of account #{kind}" unless KINDS.include?(kind)
      raise ArgumentError, "a penalty takes less than everything" unless penalty_rate >= 0 && penalty_rate < 1

      super
    end

    # Everything that moves its balance but which account it is and whose: pots alike in this can be
    # one. Not layered ones, as one can fall below what was paid into it while
    # another doesn't.
    def settings
      [ kind, growth_rate, fee_rate, access_year, penalty_rate, locked, steady, tax, basis_share, required_born, (id if layered) ]
    end

    def free_in?(year)
      access_year.nil? || year >= access_year
    end

    def locked_in?(year)
      locked && !free_in?(year)
    end

    def penalty_in(year)
      free_in?(year) ? 0 : penalty_rate
    end

    # What its balance is divided by to give what has to come out in a year, or
    # nil when nothing does.
    def divisor_in(year)
      RetirementPlan::RequiredWithdrawals.divisor(required_born, year) if required_born
    end

    # Whether what was paid in comes out on other terms than the rest.
    def layered_in?(year)
      layered && !locked && !free_in?(year)
    end

    # Whether an account on these terms is just a part of one pot that grows
    # at `rate`, for a plan that doesn't work tax out.
    def plain?(rate, year:)
      growth_rate == rate && fee_rate.zero? && !steady && free_in?(year)
    end
  end

  # One place money comes out of in a year: an account, or a layer of one.
  # `kept` is what it hands over of each dollar taken.
  Draw = Data.define(:pot, :kept, :paid_in)

  # Hashes are by account id. `withdrawals` are what left each account, the
  # `penalty` included, and `shortfall` is what was needed and could not be
  # taken out, with `locked` still in accounts out of reach. `paid_in` is what
  # is left of it at the year's end, `penalties` the penalty of each account.
  # `required` is what of the withdrawals had to come out, and `reinvested` what
  # the year didn't need of that.
  Year = Data.define(:balances, :withdrawals, :penalties, :growth, :fees, :shortfall, :locked, :paid_in, :required, :reinvested) do
    def penalty
      penalties.values.sum
    end

    def total
      balances.values.sum
    end
  end

  attr_reader :pots, :savings_to, :retirement_savings_to, :reinvested_to

  # `savings_to` is the account that takes what a year saves: the first in
  # cash unless told otherwise. `retirement_savings_to` takes what is paid
  # into a workplace plan, and falls back to the first retirement account,
  # one taxed on the way out before one that never is.
  def initialize(pots, savings_to: nil, retirement_savings_to: nil)
    raise ArgumentError, "a pool needs an account" if pots.empty?

    # Alike ones next to each other, so that #merged keeps the order.
    @pots = pots.group_by(&:settings).values.flatten
    @savings_to = known(savings_to) || pots.min_by.with_index { |pot, index| [ KINDS.index(pot.kind), index ] }.id
    @retirement_savings_to = known(retirement_savings_to) || (pots.select { |pot| pot.kind == :retirement }.min_by.with_index { |pot, index| [ pot.tax == :free ? 1 : 0, index ] })&.id || @savings_to
    # Money that had to come out can't go back into a retirement account.
    open = pots.reject { |pot| pot.kind == :retirement }
    @reinvested_to = open.any? { |pot| pot.id == @savings_to } ? @savings_to : open.min_by.with_index { |pot, index| [ KINDS.index(pot.kind), index ] }&.id || @savings_to
  end

  # The same pool with alike accounts as one, and their balances added up: the
  # totals are the same, for less work.
  def merged(balances)
    groups = pots.group_by(&:settings).values
    pool = self.class.new(groups.map(&:first), savings_to: first_alike(savings_to, groups), retirement_savings_to: first_alike(retirement_savings_to, groups))
    [ pool, groups.to_h { |alike| [ alike.first.id, alike.sum { |pot| balances.fetch(pot.id) } ] } ]
  end

  # The pool with the markets `step` a year better, or worse.
  def with_return_step(step)
    moved = pots.map { |pot| pot.steady ? pot : pot.with(growth_rate: [ pot.growth_rate + step, -1 ].max) }
    self.class.new(moved, savings_to: savings_to, retirement_savings_to: retirement_savings_to)
  end

  # The accounts money comes out of in a year, in turn: what is free to take
  # first, by kind, then what has a penalty, the smallest penalty first. Of
  # one kind, what comes out free of tax is kept longest. A layered account
  # comes twice while its growth has a penalty.
  def draws_in(year)
    (@draws ||= {})[year] ||= pots.each_with_index
      .reject { |pot, _| pot.locked_in?(year) }
      .flat_map { |pot, index| layers_of(pot, year).map { |draw| [ draw, index ] } }
      .sort_by { |draw, index| [ -draw.kept, KINDS.index(draw.pot.kind), draw.pot.tax == :free ? 1 : 0, index ] }
      .map(&:first)
  end

  def order_in(year)
    draws_in(year).map(&:pot).uniq
  end

  # What comes out of each account, by id, to hand over `amount` in a year,
  # what has to come out included.
  def drawn(balances, amount, year:, fraction: 1, paid_in: {})
    withdraw(balances, amount, year, paid_in, required_from(balances, year, fraction)).first
  end

  # `fraction` is the part of the year that counts, and `market` what
  # the markets did to a year's growth on top of the expected rate.
  def advance(balances, year:, withdrawal: 0, savings: 0, retirement_savings: 0, fraction: 1, market: 1, paid_in: {})
    required = required_from(balances, year, fraction)
    withdrawals, penalties, shortfall = withdraw(balances, withdrawal, year, paid_in, required)
    reinvested = [ required.values.sum - withdrawal, 0 ].max
    growth = {}
    fees = {}

    closing = pots.to_h do |pot|
      left = balances.fetch(pot.id) - withdrawals.fetch(pot.id, 0)
      grown = left * over(1 + pot.growth_rate, fraction) * (pot.steady ? 1 : market)
      growth[pot.id] = grown - left
      fees[pot.id] = pot.fee_rate.zero? ? 0 : grown * (1 - over(1 - pot.fee_rate, fraction))
      [ pot.id, grown - fees[pot.id] ]
    end
    closing[@savings_to] += savings
    closing[@retirement_savings_to] += retirement_savings
    closing[@reinvested_to] += reinvested

    locked = shortfall.positive? ? pots.select { |pot| pot.locked_in?(year) }.sum { |pot| balances.fetch(pot.id) } : 0
    Year.new(balances: closing, withdrawals: withdrawals, penalties: penalties, growth: growth, fees: fees, shortfall: shortfall, locked: locked,
             paid_in: paid_in_after(paid_in, withdrawals, savings, retirement_savings), required: required, reinvested: reinvested)
  end

  private
    def first_alike(id, groups)
      groups.find { |alike| alike.any? { |pot| pot.id == id } }.first.id
    end

    def known(id)
      id if pots.any? { |pot| pot.id == id }
    end

    def layers_of(pot, year)
      whole = Draw.new(pot: pot, kept: 1 - pot.penalty_in(year), paid_in: false)
      pot.layered_in?(year) ? [ Draw.new(pot: pot, kept: 1, paid_in: true), whole ] : [ whole ]
    end

    def paid_in_after(paid_in, withdrawals, savings, retirement_savings)
      pots.select(&:layered).to_h do |pot|
        added = (pot.id == @savings_to ? savings : 0) + (pot.id == @retirement_savings_to ? retirement_savings : 0)
        [ pot.id, [ paid_in.fetch(pot.id, 0) - withdrawals.fetch(pot.id, 0), 0 ].max + added ]
      end
    end

    # By account, as `fraction` of a whole year's.
    def required_from(balances, year, fraction)
      @required_pots ||= pots.select(&:required_born)
      @required_pots.each_with_object({}) do |pot, required|
        divisor = pot.divisor_in(year) or next
        amount = balances.fetch(pot.id) * fraction / divisor
        required[pot.id] = amount if amount.positive?
      end
    end

    # Takes what is needed from each account in turn, after what has to come
    # out. One with a penalty gives up more than it hands over.
    def withdraw(balances, needed, year, paid_in, required)
      withdrawals = required.dup
      penalties = {}
      needed = [ needed - required.values.sum, 0 ].max if required.any?
      return [ withdrawals, penalties, needed ] unless needed.positive?

      draws_in(year).each do |draw|
        id = draw.pot.id
        available = balances.fetch(id) - withdrawals.fetch(id, 0)
        available = [ available, paid_in.fetch(id, 0) ].min if draw.paid_in
        next unless available.positive?

        kept = draw.kept
        # Decided on what the account can hand over, so that emptying it
        # leaves nothing behind and nothing still needed.
        if available * kept <= needed
          taken = available
          needed -= available * kept
        else
          taken = needed / kept
          needed = 0
        end
        withdrawals[id] = withdrawals.fetch(id, 0) + taken
        penalties[id] = penalties.fetch(id, 0) + taken * (1 - kept)
        break if needed.zero?
      end

      [ withdrawals, penalties, needed ]
    end

    # A factor over a part of a year. BigDecimal#** is exact only for whole
    # exponents, and costly, so each is worked out once.
    def over(factor, fraction)
      return factor if fraction == 1

      (@powers ||= {})[[ factor, fraction ]] ||= factor.is_a?(Float) ? factor**fraction : factor.to_d.power(fraction, 20)
    end
end
