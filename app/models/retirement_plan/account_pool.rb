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
class RetirementPlan::AccountPool
  # What a withdrawal draws on first. Accounts of one kind go in the order
  # given.
  KINDS = %i[cash crypto taxable retirement].freeze

  # `access_year` is the first year the money is free to take out, nil when it
  # always is. Before it, a withdrawal loses `penalty_rate` of what comes out,
  # or cannot be made at all when the account is `locked`. A `steady` account
  # does not move with the markets.
  Pot = Data.define(:id, :kind, :growth_rate, :fee_rate, :access_year, :penalty_rate, :locked, :steady) do
    def initialize(id:, kind:, growth_rate:, fee_rate: 0, access_year: nil, penalty_rate: 0, locked: false, steady: false)
      raise ArgumentError, "unknown kind of account #{kind}" unless KINDS.include?(kind)
      raise ArgumentError, "a penalty takes less than everything" unless penalty_rate >= 0 && penalty_rate < 1

      super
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
  end

  # Hashes are by account id. `withdrawals` are what left each account, the
  # `penalty` included, and `shortfall` is what was needed and could not be
  # taken out, with `locked` still in accounts out of reach.
  Year = Data.define(:balances, :withdrawals, :penalty, :growth, :fees, :shortfall, :locked) do
    def total
      balances.values.sum
    end
  end

  attr_reader :pots

  # `savings_to` is the account that takes what a year saves: the first in
  # cash unless told otherwise. `retirement_savings_to` takes what is paid
  # into a workplace plan, and falls back to the first retirement account.
  def initialize(pots, savings_to: nil, retirement_savings_to: nil)
    raise ArgumentError, "a pool needs an account" if pots.empty?

    @pots = pots
    @savings_to = known(savings_to) || pots.min_by.with_index { |pot, index| [ KINDS.index(pot.kind), index ] }.id
    @retirement_savings_to = known(retirement_savings_to) || pots.find { |pot| pot.kind == :retirement }&.id || @savings_to
  end

  # `fraction` is the part of the year that counts, and `market` what
  # the markets did to a year's growth on top of the expected rate.
  def advance(balances, year:, withdrawal: 0, savings: 0, retirement_savings: 0, fraction: 1, market: 1)
    withdrawals, penalty, shortfall = withdraw(balances, withdrawal, year)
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

    locked = shortfall.positive? ? pots.select { |pot| pot.locked_in?(year) }.sum { |pot| balances.fetch(pot.id) } : 0
    Year.new(balances: closing, withdrawals: withdrawals, penalty: penalty, growth: growth, fees: fees, shortfall: shortfall, locked: locked)
  end

  private
    def known(id)
      id if pots.any? { |pot| pot.id == id }
    end

    # Takes what is needed from each account in turn. One with a penalty gives
    # up more than it hands over.
    def withdraw(balances, needed, year)
      withdrawals = {}
      penalty = 0
      return [ withdrawals, penalty, needed ] unless needed.positive?

      order_in(year).each do |pot|
        available = balances.fetch(pot.id)
        next unless available.positive?

        kept = 1 - pot.penalty_in(year)
        # Decided on what the account can hand over, so that emptying it
        # leaves nothing behind and nothing still needed.
        if available * kept <= needed
          taken = available
          needed -= available * kept
        else
          taken = needed / kept
          needed = 0
        end
        withdrawals[pot.id] = taken
        penalty += taken * (1 - kept)
        break if needed.zero?
      end

      [ withdrawals, penalty, needed ]
    end

    # Money that is free to take first, by kind, then money with a penalty,
    # the smallest penalty first.
    def order_in(year)
      (@orders ||= {})[year] ||= pots.each_with_index
        .reject { |pot, _| pot.locked_in?(year) }
        .sort_by { |pot, index| [ pot.penalty_in(year), KINDS.index(pot.kind), index ] }
        .map(&:first)
    end

    # A factor over a part of a year. BigDecimal#** is exact only for whole
    # exponents, and costly, so each is worked out once.
    def over(factor, fraction)
      return factor if fraction == 1

      (@powers ||= {})[[ factor, fraction ]] ||= factor.is_a?(Float) ? factor**fraction : factor.to_d.power(fraction, 20)
    end
end
