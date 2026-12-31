# What a year's pay puts into retirement accounts, once it is held to the yearly
# limits, and what that leaves of the pay.
#
# Pure, like RetirementPlan::Simulation, which hands in what each income pays in
# each span of the year. A limit is for the year, so it is spread over the spans
# as the pay is.
class RetirementPlan::PaySavings
  # Of one span: `fixed` goes in whatever the year leaves, `flexible` only out of
  # what it saves, both by RetirementPlan::Stretch::Deposit. `lost` is what the
  # limits take off the income as the simulation counts it.
  Span = Data.define(:fixed, :flexible, :lost)

  attr_reader :spans

  # @param received [Array<Array>] each span's incomes, as [ stream, amount ]
  # @param left [RetirementPlan::ContributionLimits::Left, nil]
  def initialize(received, left: nil)
    @left = left
    # By the stream itself: comparing all that is in one takes long.
    @paid = {}.compare_by_identity
    received.each { |incomes| incomes.each { |stream, amount| @paid[stream] = @paid.fetch(stream, 0) + amount if amount.positive? } }
    @allowed = {}.compare_by_identity
    @paid.each { |stream, amount| @allowed[stream] = stream.contributions.map { |one| [ one, allowed_of(one, amount) ] } }
    @spans = received.map { |incomes| span_of(incomes) }
  end

  # The year's incomes as RetirementPlan::Taxes.income takes them. What an
  # employer puts into a Roth is income, but not pay.
  def taxed
    treated.flat_map do |stream, amount|
      roth = @allowed.fetch(stream).select { |one, _| one.roth_employer }.sum(BigDecimal("0")) { |_, allowed| allowed.employer }
      [ [ stream.treatment.with(untaxed_share: untaxed_of(stream) / amount), amount ],
        ([ RetirementPlan::Taxes::Treatment.new(kind: :other, earner: stream.treatment.earner, counted_share: 1, untaxed_share: 0), roth ] if roth.positive?) ].compact
    end
  end

  # What of those went in without tax: theirs, and the employer's.
  def untaxed
    treated.keys.sum(BigDecimal("0")) do |stream|
      untaxed_of(stream) + @allowed.fetch(stream).reject { |one, _| one.roth_employer }.sum(BigDecimal("0")) { |_, allowed| allowed.employer }
    end
  end

  private
    def treated
      @treated ||= @paid.select { |stream, _| stream.treatment }
    end

    def allowed_of(contribution, amount)
      own, employer = amount * contribution.own, amount * contribution.employer
      return @left.take(contribution, own: own, employer: employer) if @left

      RetirementPlan::ContributionLimits::Allowed.new(own: own, catch_up: BigDecimal("0"), employer: employer)
    end

    def untaxed_of(stream)
      @allowed.fetch(stream).sum(BigDecimal("0")) { |one, allowed| before_tax(one, allowed) }
    end

    def before_tax(contribution, allowed)
      return BigDecimal("0") unless contribution.pretax

      allowed.own - (contribution.roth_catch_up ? allowed.catch_up : 0)
    end

    def span_of(incomes)
      fixed, flexible = Hash.new(BigDecimal("0")), Hash.new(BigDecimal("0"))
      lost = BigDecimal("0")
      incomes.each do |stream, amount|
        next unless amount.positive?

        whole = @paid.fetch(stream)
        @allowed.fetch(stream).each do |one, allowed|
          before_tax = before_tax(one, allowed)
          own = one.always ? fixed : flexible
          own[deposit(one, taxed: false)] += before_tax * amount / whole
          own[deposit(one, taxed: true)] += (allowed.own - before_tax) * amount / whole
          fixed[deposit(one, taxed: one.roth_employer)] += allowed.employer * amount / whole

          relief = one.pretax ? (whole * one.own - before_tax) * one.relief_rate : 0
          lost += (whole * one.employer - allowed.employer + relief) * amount / whole
        end
      end
      Span.new(fixed: fixed.select { |_, amount| amount.positive? }, flexible: flexible.select { |_, amount| amount.positive? }, lost: lost)
    end

    def deposit(contribution, taxed:)
      RetirementPlan::Stretch::Deposit.new(account_id: contribution.account_id, taxed: taxed)
    end
end
