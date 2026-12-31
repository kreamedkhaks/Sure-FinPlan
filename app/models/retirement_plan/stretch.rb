# Months in a row that all move the same money: what comes out as each month
# starts, and what goes in as it ends. A year is one of these, or two when the
# plan retires partway through it.
#
# Pure, like RetirementPlan::Simulation. Equal months are worked out together
# rather than one by one, which gives the same figures for far less work.
#
# `share` is the part of a year they cover. `withdrawal`, `savings` and
# `workplace`, savings that go into a workplace plan, are what all the months
# come to: `workplace` is by Deposit, or an amount for the plan to place.
# `one_off` comes out and `received` goes in once, as the first month
# starts. `held` is what the year has set aside by the last month's end for
# spending still to come, `held_from` the same as the first month starts, and
# `month` the month of the year, from 1, they start in.
class RetirementPlan::Stretch < Data.define(:share, :withdrawal, :savings, :deposits, :one_off, :received, :held, :held_from, :month)
  MONTHS = 12
  DIGITS = 25
  # Half a cent. An amount the money falls short by is only an amount from here.
  SLACK = BigDecimal("0.005")

  # Money for a retirement account, and whether it was taxed before it goes in.
  # Without an account, the RetirementPlan::AccountPool picks one.
  Deposit = Data.define(:account_id, :taxed) do
    def initialize(account_id: nil, taxed: false) = super
  end

  # Part of a year, what its income leaves after its spending, before tax, and
  # what its pay puts into a workplace plan if it saves as much. `fixed` is what
  # goes in whether it does or not, and is off `net` already. Both are as
  # Stretch's `workplace` is. `one_offs` is what one-off payments
  # bring in as it starts, or cost when below zero.
  Part = Data.define(:share, :net, :workplace, :month, :one_offs, :fixed) do
    def initialize(share:, net:, workplace: 0, month: 1, one_offs: 0, fixed: {})
      super(share:, net:, workplace: RetirementPlan::Stretch.deposits(workplace), month:, one_offs:, fixed: RetirementPlan::Stretch.deposits(fixed))
    end
  end
  # What a balance comes to: `closing`, with `short` of what was to come out.
  Passed = Data.define(:closing, :short)

  class << self
    # An amount alone as a deposit without an account.
    def deposits(amounts)
      return amounts if amounts.is_a?(Hash)

      amounts.zero? ? {} : { Deposit.new => amounts.to_d }
    end

    def add_deposits(some, others)
      some.merge(others) { |_, one, other| one + other }
    end

    # A year's parts as stretches, once `bill`, the year's tax, is paid evenly
    # over it. What a year brings in pays for the rest of that year before any
    # of it is saved, so money doesn't go into an account to come out again.
    # What a one-off payment costs comes out of the accounts, not out of the
    # year's saving.
    def year(parts, bill: 0)
      nets = after_tax(parts, bill)
      still_needed = BigDecimal("0")
      # From the last part back, what each saves and puts in of its one-offs.
      put_in = parts.zip(nets).reverse.map do |part, net|
        still_needed -= [ net, 0 ].min
        [ net, part.one_offs ].map do |amount|
          kept_back = [ amount, still_needed ].min.clamp(0, nil)
          still_needed -= kept_back
          [ amount, 0 ].max - kept_back
        end
      end.reverse

      held = BigDecimal("0")
      stretches = parts.each_with_index.map do |part, n|
        saved, received = put_in[n]
        needed = [ -nets[n], 0 ].max
        held += [ part.one_offs, 0 ].max - received
        held_from = held
        covered = [ held, needed ].min
        held += [ nets[n], 0 ].max - saved - covered
        new(share: part.share, month: part.month, withdrawal: needed - covered, savings: saved, held: held, held_from: held_from, one_off: [ -part.one_offs, 0 ].max, received: received)
      end
      into_workplace(stretches, parts.map(&:workplace)).zip(parts).map { |stretch, part| part.fixed.empty? ? stretch : stretch.with(deposits: add_deposits(stretch.deposits, part.fixed)) }
    end

    # What a balance, an amount taken out evenly over `months` as each starts,
    # and one put in evenly as each ends come to, when a balance grows by
    # `growth` over all of them.
    def factors(growth, months)
      return [ growth, growth, 1 ] if months == 1

      monthly = part_of(growth, BigDecimal(1).div(months, DIGITS))
      grown = monthly - 1
      saved = grown.abs < 1e-9 ? 1 : (growth - 1) / (grown * months)
      [ growth, saved * monthly, saved ]
    end

    # A growth factor over a part of its time. BigDecimal#** is exact only for
    # whole exponents.
    def part_of(growth, share)
      return growth if share == 1

      growth.is_a?(Float) ? growth**share.to_f : growth.to_d.power(share, DIGITS)
    end

    private
      # The last part takes what is left of the bill, so that all of it is paid.
      def after_tax(parts, bill)
        whole = parts.sum(&:share)
        paid = 0
        parts.map.with_index(1) do |part, n|
          share = n == parts.size ? bill - paid : bill * part.share / whole
          paid += share
          part.net - share
        end
      end

      def parts_of(amount, split, whole)
        return {} if amount.zero?
        return split if amount == whole

        split.transform_values { |wanted| split.one? ? amount : amount * wanted / whole }
      end

      # Each part's own first, then from what the others save. When a year saves
      # less than its pay puts into a workplace plan, all it saves goes there.
      def into_workplace(stretches, wanted)
        return stretches if wanted.all?(&:empty?)

        workplace = wanted.map { |deposits| deposits.values.sum }
        split = wanted.reduce { |some, others| add_deposits(some, others) }
        whole = workplace.sum
        monthly = stretches.zip(workplace).map { |stretch, amount| [ stretch.savings, amount ].min }
        left = workplace.sum - monthly.sum
        stretches.zip(monthly).map do |stretch, own|
          more = [ stretch.savings - own, left ].min
          at_once = [ stretch.received, left - more ].min
          left -= more + at_once
          stretch.with(savings: stretch.savings - own - more, received: stretch.received - at_once, deposits: parts_of(own + more + at_once, split, whole))
        end
      end
  end

  # `workplace` is another way to give `deposits`.
  def initialize(share: 1, withdrawal: 0, savings: 0, workplace: 0, deposits: self.class.deposits(workplace), one_off: 0, received: 0, held: 0, held_from: 0, month: 1)
    super(share: share.to_d, withdrawal: withdrawal.to_d, savings: savings.to_d, deposits: deposits, one_off: one_off.to_d, received: received.to_d, held: held.to_d, held_from: held_from.to_d, month: month)
  end

  # At least one: the last days of a month are one as well.
  def months
    [ (share * MONTHS).round, 1 ].max
  end

  # The same months one by one.
  def by_month
    count = months
    return [ self ] if count == 1

    share_of_one = share.div(count, DIGITS)
    count.times.map do |n|
      set_aside = ->(passed) { held_from + (held - held_from) * passed / count }
      with(share: share_of_one, withdrawal: withdrawal / count, savings: savings / count, deposits: deposits.transform_values { |amount| amount / count }, month: [ month + n, MONTHS ].min,
           one_off: n.zero? ? one_off : 0, received: n.zero? ? received : 0, held_from: set_aside.(n), held: set_aside.(n + 1))
    end
  end

  def workplace
    deposits.values.sum(BigDecimal("0"))
  end

  # What the accounts have to hand over, and what is put into them.
  def withdrawn
    withdrawal + one_off
  end

  def contribution
    savings + workplace + received
  end

  # Takes one balance through it, growing by `growth` in all.
  def through(value, growth)
    return Passed.new(closing: value * 0, short: withdrawn - [ value, 0 ].max) if one_off > value + SLACK && withdrawn.positive?

    value = [ value - one_off, 0 ].max + received
    kept, out, into = self.class.factors(growth, months)
    closing = value * kept - withdrawal * out + (savings + workplace) * into
    return Passed.new(closing: closing, short: 0) if withdrawal.zero? || closing >= -SLACK

    Passed.new(closing: value * 0, short: withdrawal - taken_from(value, growth))
  end

  private
    # What comes out before the money runs out.
    def taken_from(value, growth)
      monthly = self.class.part_of(growth, BigDecimal(1).div(months, DIGITS))
      months.times.sum do
        taken = [ value, withdrawal / months ].min
        value = (value - taken) * monthly
        taken
      end
    end
end
