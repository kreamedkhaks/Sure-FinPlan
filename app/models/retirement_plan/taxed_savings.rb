# A plan's savings by how money taken out of them is taxed, so a withdrawal can
# be told apart into what is taxed as income, what is a gain and what is free.
#
# One pot, which draws on each kind in proportion to what it holds.
# RetirementPlan::AccountLedger keeps one of these for each account.
class RetirementPlan::TaxedSavings
  # `taxable` was taxed before it went in and owes tax on its gains, `basis` is
  # what was paid for it, `deferred` is taxed as it comes out, and `free` never.
  Mix = Data.define(:taxable, :basis, :deferred, :free) do
    def initialize(taxable: 0, basis: taxable, deferred: 0, free: 0)
      super(taxable: taxable.to_f, basis: basis.to_f, deferred: deferred.to_f, free: free.to_f)
    end
  end

  # `alike` as in #add.
  def initialize(mix, alike: false)
    @alike = alike
    @taxable, @basis, @deferred, @free = [ mix.taxable, mix.basis, mix.deferred, mix.free ].map { |amount| [ amount, 0.0 ].max }
  end

  # What a year's withdrawals bring that is taxed as income, and what is a gain.
  def taxed_part(stretches, _year = nil)
    taxed_part_of(stretches.sum(&:withdrawn))
  end

  def taxed_part_of(amount)
    RetirementPlan::Taxes::Drawn.new(income: amount.to_f * income_share, gain: amount.to_f * gain_share)
  end

  # Takes the pot through the months of a RetirementPlan::TaxedFlows::Year.
  def pass(year, stretches, bill: nil)
    saved = stretches.sum(&:contribution)
    withdrawn = stretches.sum(&:withdrawn)
    closing = stretches.reduce(total.to_d) do |value, stretch|
      stretch.through(value, RetirementPlan::Stretch.part_of(year.growth.to_d, stretch.share / year.share)).closing
    end
    move(withdrawn: withdrawn, growth: closing - total.to_d + withdrawn - saved)
    add(saved, untaxed: year.untaxed)
  end

  # Takes out a year's withdrawals and adds its growth. The two happen side by
  # side, so more can come out than the year opened with. What comes out takes
  # its part of the cost with it, as #taxed_part_of has it.
  def move(withdrawn:, growth:)
    return unless total.positive?

    left = [ (total + growth.to_f - withdrawn.to_f) / total, 0 ].max
    cost_left = [ 1 - withdrawn.to_f / total, 0 ].max
    basis = left.zero? ? 0.0 : @basis * cost_left
    scale(left)
    @basis = basis
  end

  # What will be taxed as income when it comes out.
  attr_reader :deferred

  def gain
    [ @taxable - @basis, 0 ].max
  end

  def total
    @taxable + @deferred + @free
  end

  # Of each dollar withdrawn now, what is taxed as income.
  def income_share
    total.positive? ? @deferred / total : 0.0
  end

  # And what is a long-term gain.
  def gain_share
    total.positive? ? gain / total : 0.0
  end

  # `untaxed` of it goes into a workplace plan before tax, and the rest is
  # invested after it. With `alike` it goes in as the savings are split now, for
  # a plan that doesn't say where its savings go.
  def add(amount, untaxed: 0, alike: @alike)
    amount = amount.to_f
    if alike && total.positive?
      taxable = amount * @taxable / total
      @deferred += amount * @deferred / total
      @free += amount * @free / total
    else
      untaxed = [ untaxed.to_f, amount ].min
      taxable = amount - untaxed
      @deferred += untaxed
    end
    @taxable += taxable
    @basis += taxable
  end

  # Growth that was taxed as it came in.
  def add_basis(amount)
    @basis += amount.to_f
  end

  # Money that will be taxed as an account of a kind is, whatever is in it.
  def add_as(kind, amount)
    case kind
    when :deferred then @deferred += amount.to_f
    when :free then @free += amount.to_f
    else add(amount, alike: false)
    end
  end

  private
    def scale(factor)
      @taxable *= factor
      @basis *= factor
      @deferred *= factor
      @free *= factor
    end
end
