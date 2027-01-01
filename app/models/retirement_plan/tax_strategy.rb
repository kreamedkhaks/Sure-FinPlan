# How a plan uses the years it pays little tax: an income to stay within, and
# what is done up to it.
#
#   convert  moves pre-tax money to a Roth, paying the tax on it now
#   shield   stops taking pre-tax money out there, and lives on tax-free money
#            first. Pre-tax money still pays when nothing else is left.
#   harvest  sells investments and buys them back, so that their gain is taxed
#            now and their cost starts again from there
#
# `target` says what the income goes by:
#
#   :bracket    the top of a federal bracket, `bracket` its rate in percent
#   :surcharge  where Medicare adds more than `surcharge_tier` surcharges, from
#               the first year whose income counts for one: see #runs_in?
#   :subsidy    `subsidy_limit` percent of the poverty level
#   :income     `income_target`, taxable, in the money of `base_year`
#
# The others can be set as well, each as a further limit: `gains_bracket` keeps
# gains from being taxed above its rate, `avoid_investment_tax` keeps income
# below where that tax starts, and `subsidy_limit` and `surcharge_tier` count in
# the years that health insurance depends on. Nil for none.
#
# `harvest_gains_bracket` is one that only harvesting stops at, so conversions
# still fill the target. With `gains_bracket` as well, the lower counts.
#
# Each of the three runs over its own years inside the strategy's `years`. A
# range open at an end has nil there. Caps are a year's, in the money of
# `base_year`, nil for none. `converting_from` and `harvesting_from` are the ids
# of the only accounts those draw on, none for all of them.
#
# `links` has, for a range that follows milestones, the ids its start and its end
# do, nil for an end that doesn't. #with_moments gives those ranges their years.
RetirementPlan::TaxStrategy = Data.define(:target, :bracket, :surcharge_tier, :subsidy_limit, :income_target, :gains_bracket, :avoid_investment_tax,
                                          :convert, :shield, :harvest, :years, :converting, :shielding, :harvesting, :conversion_cap, :harvest_cap, :harvest_gains_bracket, :converting_from, :harvesting_from,
                                          :base_year, :inflation_rate, :links) do
  def initialize(target: :bracket, bracket: nil, surcharge_tier: nil, subsidy_limit: nil, income_target: nil, gains_bracket: nil, avoid_investment_tax: false,
                 convert: false, shield: false, harvest: false, years: (nil..), converting: (nil..), shielding: (nil..), harvesting: (nil..),
                 conversion_cap: nil, harvest_cap: nil, harvest_gains_bracket: nil, converting_from: [], harvesting_from: [], base_year: nil, inflation_rate: 0, links: {})
    super
  end

  # Whether any of its years wait for a milestone to say when.
  def linked?
    links.any?
  end

  # With the years its milestones give it: see RetirementPlan::StrategyWindows.
  # What starts with one that is never reached never runs, and what stops with it
  # runs on.
  # @param moments [Hash] a RetirementPlan::Simulation's
  def with_moments(moments)
    return self unless linked?

    with(**links.to_h { |range, (from, to)| [ range, first_year(from, moments, public_send(range).begin)..last_year(to, moments, public_send(range).end) ] })
  end

  # Whether a year's income matters to the target. Filling up to a surcharge
  # years before Medicare looks at income would only bring tax forward.
  # @param health [RetirementPlan::HealthCosts]
  def runs_in?(year, health:)
    target != :surcharge || health.nil? || health.surcharge_ahead?(year)
  end

  def converts_in?(year)
    convert && years.cover?(year) && converting.cover?(year)
  end

  def shields_in?(year)
    shield && years.cover?(year) && shielding.cover?(year)
  end

  def harvests_in?(year)
    harvest && years.cover?(year) && harvesting.cover?(year)
  end

  # How much more income, or `as: :gain` more in harvested gains, fits in a year
  # on top of `income`: the lowest of its target and its limits.
  # @param taxes [RetirementPlan::Taxes]
  # @param health [RetirementPlan::HealthCosts]
  # @param coverage [RetirementPlan::HealthCosts::Coverage, nil] the year's
  def room(year, income, taxes:, health:, coverage: nil, partner_share: 0.5, as: :income)
    options = { partner_share: partner_share, as: as }
    [
      (taxes.room(year, income, bracket: bracket, **options) if target == :bracket),
      (taxes.taxable_room(year, income, top: in_money_of(year, income_target), **options) if target == :income),
      (taxes.gains_room(year, income, bracket: gains_bracket, **options) if gains_bracket),
      (taxes.gains_room(year, income, bracket: harvest_gains_bracket, **options) if harvest_gains_bracket && as == :gain),
      (taxes.untaxed_investment_room(year, income, **options) if avoid_investment_tax),
      health&.room(year, income, coverage, self, **options)
    ].compact.min
  end

  # Those of these pots it converts from, or harvests in.
  def converted_among(pots)
    chosen(pots, converting_from)
  end

  def harvested_among(pots)
    chosen(pots, harvesting_from)
  end

  # Nil without one.
  def conversion_cap_in(year)
    conversion_cap && in_money_of(year, conversion_cap)
  end

  def harvest_cap_in(year)
    harvest_cap && in_money_of(year, harvest_cap)
  end

  private
    def first_year(id, moments, otherwise)
      return otherwise if id.nil?

      moments[id] ? RetirementPlan::StrategyWindows.first_year(moments[id]) : Float::INFINITY
    end

    def last_year(id, moments, otherwise)
      return otherwise if id.nil?

      moments[id] && RetirementPlan::StrategyWindows.first_year(moments[id]) - 1
    end

    # A choice of accounts that no longer fund the plan is as good as none.
    def chosen(pots, ids)
      pots.select { |pot| ids.include?(pot.id) }.presence || pots
    end

    def in_money_of(year, amount)
      amount.to_f * (1 + inflation_rate.to_f)**(year - base_year)
    end
end
