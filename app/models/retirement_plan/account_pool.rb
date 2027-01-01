# The accounts that fund a plan, each with its own growth, fee and access, and
# what one year does to them.
#
# Pure, like RetirementPlan::Simulation, and it keeps no balances: a year
# takes the opening ones and returns the closing ones.
# RetirementPlan::AccountReplay does the same under simulated markets.
#
# A year goes month by month, as in the Simulation: withdrawals come out as a
# month starts, what is left grows, and savings go in as it ends. The fee is
# taken from the grown balance, before savings. With every account on one rate,
# without fees or limits on access, the total is the Simulation's.
#
# What was paid into a `layered` account, a Roth, comes out before its growth
# and without a penalty. How much of that is left is handed in and out as
# `paid_in`, beside the balances.
#
# An account with a `required_born` has to give up a share each year from an
# age: see RetirementPlan::RequiredWithdrawals. A month's part of that comes out
# before anything else and pays for what the month needs. What is left of it
# goes back in as the month ends, to an account that isn't for retirement.
class RetirementPlan::AccountPool
  KINDS = %i[cash crypto taxable retirement].freeze

  # The types of money a withdrawal can draw on, in the usual order. Accounts of
  # one type go in the order given. `roth_paid_in` is what was paid into a
  # `layered` account while the rest of it has a penalty, and `tax_free` a
  # retirement account that owes nothing, a Roth among them.
  SOURCES = %i[cash crypto taxable pretax health roth_paid_in tax_free].freeze

  # `access_year` and `access_month` say when the money is free to take out from,
  # with no year when it always is. Before then, a withdrawal loses `penalty_rate` of what comes out,
  # or cannot be made at all when the account is `locked`. A `steady` account
  # does not move with the markets.
  #
  # `tax` is how a withdrawal is taxed: :taxable on its gains, :deferred as
  # income, :free not at all, or nil when the plan does not work tax out.
  # `basis_share` is the part of a taxable balance that is not a gain, and
  # `owner` whose it is: :you, :partner or :both. `required_born` is the year of
  # birth its required withdrawals go by, nil without any. `interest_rate` and
  # `dividend_rate` are the parts of its growth that are taxed each year.
  # `source` is the one of SOURCES it goes by.
  Pot = Data.define(:id, :kind, :growth_rate, :fee_rate, :access_year, :penalty_rate, :locked, :steady, :tax, :basis_share, :layered, :owner,
                    :required_born, :interest_rate, :dividend_rate, :access_month, :source, :glide_path) do
    def initialize(id:, kind:, growth_rate:, fee_rate: 0, access_year: nil, penalty_rate: 0, locked: false, steady: false, tax: nil, basis_share: 1, layered: false, owner: :both,
                   required_born: nil, interest_rate: 0, dividend_rate: 0, access_month: 1, glide_path: nil, source: kind == :retirement ? (tax == :free ? :tax_free : :pretax) : kind)
      raise ArgumentError, "unknown kind of account #{kind}" unless KINDS.include?(kind)
      raise ArgumentError, "unknown source #{source}" unless SOURCES.include?(source)
      raise ArgumentError, "a penalty takes less than everything" unless penalty_rate >= 0 && penalty_rate < 1

      super
    end

    # Everything that moves its balance but which account it is and whose: pots alike in this can be
    # one. Not layered ones, as one can fall below what was paid into it while
    # another doesn't.
    def settings
      [ kind, growth_rate, glide_path, fee_rate, access_year, access_month, penalty_rate, locked, steady, tax, basis_share, required_born, source, (id if layered) ]
    end

    def growth_in(year)
      glide_path ? glide_path.in_year(year).growth : growth_rate
    end

    def income_rates(year)
      return [ interest_rate, dividend_rate ] unless glide_path && tax == :taxable

      mix = glide_path.in_year(year)
      [ mix.interest, mix.dividend ]
    end

    def free_in?(year, month = 1)
      access_year.nil? || year > access_year || (year == access_year && month >= access_month)
    end

    def locked_in?(year, month = 1)
      locked && !free_in?(year, month)
    end

    def penalty_in(year, month = 1)
      free_in?(year, month) ? 0 : penalty_rate
    end

    # Whether anything can be put in and taken out again, and its growth is taxed.
    def brokerage?
      source == :taxable && tax != :free && access_year.nil?
    end

    # What its balance is divided by to give what has to come out in a year, or
    # nil when nothing does.
    def divisor_in(year)
      RetirementPlan::RequiredWithdrawals.divisor(required_born, year) if required_born
    end

    # Whether what was paid in comes out on other terms than the rest.
    def layered_in?(year, month = 1)
      layered && !locked && !free_in?(year, month)
    end

    # Whether an account on these terms is just a part of one pot that grows
    # at `rate`, for a plan that doesn't work tax out.
    def plain?(rate, year:)
      !glide_path && growth_rate == rate && fee_rate.zero? && !steady && free_in?(year)
    end
  end

  # One place money comes out of in a year: an account, or a layer of one.
  # `kept` is what it hands over of each dollar taken, and a `limited` one gives
  # no more than the year's allowance.
  Draw = Data.define(:pot, :kept, :paid_in, :limited) do
    def initialize(pot:, kept:, paid_in:, limited: false) = super

    def source
      paid_in ? :roth_paid_in : pot.source
    end
  end

  # Hashes are by account id. `withdrawals` are what left each account, the
  # `penalty` included, and `shortfall` is what was needed and could not be
  # taken out, with `locked` still in accounts out of reach. `paid_in` is what
  # is left of it at the year's end, `penalties` the penalty of each account.
  # `required` is what of the withdrawals had to come out, and `reinvested` what
  # the year didn't need of that. `early_growth` is what of the withdrawals was
  # the growth of a layered account that hadn't opened yet.
  Year = Data.define(:balances, :withdrawals, :penalties, :growth, :fees, :shortfall, :locked, :paid_in, :required, :reinvested, :early_growth, :saved) do
    def penalty
      penalties.values.sum
    end

    def total
      balances.values.sum
    end
  end

  attr_reader :targets, :pots, :savings_to, :retirement_savings_to, :reinvested_to, :sources

  # `savings_to` is the account that takes what a year saves: the first in
  # cash unless told otherwise. `retirement_savings_to` takes what is paid
  # into a workplace plan, and falls back to the first retirement account,
  # one taxed on the way out before one that never is. `reinvested_to` takes what
  # had to come out and wasn't needed. `sources` is every one of SOURCES in the
  # order to draw on them.
  def initialize(pots, targets: [], savings_to: nil, retirement_savings_to: nil, reinvested_to: nil, sources: SOURCES)
    raise ArgumentError, "a pool needs an account" if pots.empty?
    raise ArgumentError, "an order needs every source" unless sources.sort == SOURCES.sort

    @sources = sources
    # Alike ones next to each other, so that #merged keeps the order.
    @pots = pots.group_by(&:settings).values.flatten
    @savings_to = known(savings_to) || pots.min_by.with_index { |pot, index| [ KINDS.index(pot.kind), index ] }.id
    @targets = targets.filter_map do |id, amount|
      next unless pots.any? { |pot| pot.id == id && pot.kind.in?(%i[cash taxable]) }

      [ id, amount.to_d ]
    end
    @retirement_savings_to = known(retirement_savings_to) || (pots.select { |pot| pot.kind == :retirement }.min_by.with_index { |pot, index| [ pot.tax == :free ? 1 : 0, index ] })&.id || @savings_to
    # Money that had to come out can't go back into a retirement account.
    open = pots.reject { |pot| pot.kind == :retirement }
    @reinvested_to = known(reinvested_to) || (open.any? { |pot| pot.id == @savings_to } ? @savings_to : open.min_by.with_index { |pot, index| [ KINDS.index(pot.kind), index ] }&.id || @savings_to)
  end

  # The same pool with alike accounts as one, and their balances added up: the
  # totals are the same, for less work.
  def merged(balances)
    return [ self, balances ] if targets.any?

    groups = pots.group_by(&:settings).values
    pool = self.class.new(groups.map(&:first), savings_to: first_alike(savings_to, groups), retirement_savings_to: first_alike(retirement_savings_to, groups),
                                               reinvested_to: first_alike(reinvested_to, groups), sources: sources)
    [ pool, groups.to_h { |alike| [ alike.first.id, alike.sum { |pot| balances.fetch(pot.id) } ] } ]
  end

  # The pool with the markets `step` a year better, or worse.
  def with_return_step(step)
    moved = pots.map { |pot| pot.steady ? pot : pot.with(growth_rate: [ pot.growth_rate + step, -1 ].max, glide_path: pot.glide_path&.shifted(step)) }
    self.class.new(moved, targets: targets, savings_to: savings_to, retirement_savings_to: retirement_savings_to, reinvested_to: reinvested_to, sources: sources)
  end

  def with_sources(sources)
    self.class.new(pots, targets: targets, savings_to: savings_to, retirement_savings_to: retirement_savings_to, reinvested_to: reinvested_to, sources: sources)
  end

  def with_reinvested_to(id)
    self.class.new(pots, targets: targets, savings_to: savings_to, retirement_savings_to: retirement_savings_to, reinvested_to: id, sources: sources)
  end

  # The accounts money comes out of in a month, in turn: what is free to take
  # first, by source, then what has a penalty, the smallest penalty first. Of
  # one source, what comes out free of tax is kept longest. A layered account
  # comes twice while its growth has a penalty.
  def draws_in(year, month = 1)
    (@draws ||= {})[year * 12 + month] ||= pots.each_with_index
      .reject { |pot, _| pot.locked_in?(year, month) }
      .flat_map { |pot, index| layers_of(pot, year, month).map { |draw| [ draw, index ] } }
      .sort_by { |draw, index| [ -draw.kept, sources.index(draw.source), draw.pot.tax == :free ? 1 : 0, index ] }
      .map(&:first)
  end

  # The same with an allowance for what comes out untaxed so far: once that is
  # used, everything free to take goes before any more of it. A penalty is still
  # paid last.
  def shielded_draws_in(year, month = 1)
    (@shielded_draws ||= {})[year * 12 + month] ||= begin
      free, early = draws_in(year, month).partition { |draw| draw.kept == 1 }
      untaxed = free.select { |draw| draw.pot.tax == :deferred }
      free.map { |draw| draw.with(limited: draw.pot.tax == :deferred) } + untaxed + early
    end
  end

  def order_in(year)
    draws_in(year).map(&:pot).uniq
  end

  # The months of a year, but for its first, that an account opens in: the
  # stretches of a year have to end before each.
  def openings_in(year)
    pots.select { |pot| pot.access_year == year && pot.access_month > 1 }.map(&:access_month).uniq.sort
  end

  # The accounts whose money can move to a Roth when their owner has one.
  def pretax
    @pretax ||= pots.select { |pot| pot.source == :pretax && pot.tax == :deferred && !pot.locked }
  end

  # Those whose owner does, and the one it moves to: their own.
  def convertible
    @convertible ||= pretax.select { |pot| roth_for(pot) }
  end

  # The accounts whose gains can be taken before they are needed.
  def harvestable
    @harvestable ||= pots.select { |pot| pot.tax == :taxable && !pot.locked }
  end

  # The account a RetirementPlan::Stretch::Deposit goes into. Money taxed before
  # goes to the owner's Roth and the rest to one taxed on the way out, where they
  # have it, whichever of the two was named.
  def deposit_to(deposit)
    (@deposit_to ||= {})[deposit] ||= begin
      pot = pots.find { |one| one.id == (known(deposit.account_id) || retirement_savings_to) }
      other = if pot.kind == :retirement
        deposit.taxed ? (roth_for(pot) if pot.tax == :deferred) : (pretax.find { |one| one.owner == pot.owner } if pot.tax == :free)
      end
      (other || pot).id
    end
  end

  def roth_for(pot)
    pots.find { |one| one.kind == :retirement && one.tax == :free && one.owner == pot.owner }
  end

  # `stretches` are the year's months, or a year of the amounts given: see
  # RetirementPlan::Stretch. `fraction` is the part of the year that counts then.
  # `allowance` is what the year may take out untaxed so far before it turns to
  # other money, nil for any amount. Yields the balances after each stretch,
  # with the shortfall and the penalties of the year so far.
  def advance(balances, year:, withdrawal: 0, savings: 0, retirement_savings: 0, fraction: 1, paid_in: {}, allowance: nil,
              stretches: [ RetirementPlan::Stretch.new(share: fraction, withdrawal:, savings:, workplace: retirement_savings) ])
    required = required_from(balances, year, stretches.sum(&:share))
    walk = Walk.new(self, balances, paid_in, year: year, required: required, share: stretches.sum(&:share), allowance: allowance)
    stretches.each do |stretch|
      walk.through(stretch)
      yield walk.balances, walk.shortfall, walk.penalties.values.sum if block_given?
    end

    locked = walk.shortfall.positive? ? pots.select { |pot| pot.locked_in?(year, stretches.first.month) }.sum { |pot| balances.fetch(pot.id) } : 0
    Year.new(balances: walk.balances, withdrawals: walk.withdrawals, penalties: walk.penalties, growth: walk.growth, fees: walk.fees, shortfall: walk.shortfall,
             locked: locked, paid_in: walk.paid_in, required: required, reinvested: walk.reinvested, early_growth: walk.early_growth, saved: walk.saved)
  end

  # RetirementPlan::Stretch.factors for a pot over `share` of a year, its fee
  # off, with what a month grows by and what of it the fee leaves. Costly in
  # BigDecimal, so each is worked out once.
  def factors_for(pot, share, months, year:)
    rate = pot.growth_in(year)
    (@factors ||= {})[[ rate, pot.fee_rate, share, months ]] ||= begin
      stretch = RetirementPlan::Stretch
      growth = stretch.part_of(1 + rate, share)
      kept = stretch.part_of(1 - pot.fee_rate, share)
      month = BigDecimal(1).div(months, stretch::DIGITS)
      [ *stretch.factors(growth * kept, months), stretch.part_of(growth, month), stretch.part_of(kept, month) ]
    end
  end

  private
    def first_alike(id, groups)
      groups.find { |alike| alike.any? { |pot| pot.id == id } }.first.id
    end

    def known(id)
      id if pots.any? { |pot| pot.id == id }
    end

    def layers_of(pot, year, month)
      whole = Draw.new(pot: pot, kept: 1 - pot.penalty_in(year, month), paid_in: false)
      pot.layered_in?(year, month) ? [ Draw.new(pot: pot, kept: 1, paid_in: true), whole ] : [ whole ]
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
end
