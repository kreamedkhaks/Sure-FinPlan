# What a household's income changes about its health insurance: the surcharges
# on Medicare, and the subsidy that pays part of marketplace insurance.
#
# The premiums themselves are lines of the plan. This is what a year pays on top
# of them, or gets back, so it is settled along with the year's tax.
#
# Pure, like RetirementPlan::Taxes, which says what income counts: in Float, in
# the money of the year, with every limit growing with inflation from its
# table's year.
class RetirementPlan::HealthCosts
  TABLES = Rails.application.config_for(:us_health_insurance)
  MEDICARE = TABLES[:medicare]
  MARKETPLACE = TABLES[:marketplace]
  MEDICARE_AGE = 65
  # A year's surcharge goes by the income of this many years before.
  LOOKBACK = 2
  # Limits a strategy can keep to: the subsidy's in percent of the poverty level,
  # where help changes, and the number of surcharges it accepts.
  SUBSIDY_LIMITS = [ 100, 138, 150, 200, 250, 300, MARKETPLACE[:limit] ].freeze
  SURCHARGE_TIERS = MEDICARE[:surcharges].each_index.to_a.freeze
  # Money is rounded to the cent on its way here.
  ROUNDING = 1.0

  # What a year has of each: the marketplace `premium`, and the shares of the
  # year `insured` with it and on `medicare`. `medicare_ahead` says whether the
  # year's income will count for a surcharge.
  Coverage = Data.define(:premium, :insured, :medicare, :medicare_ahead) do
    def scaled(factor)
      with(premium: premium * factor, insured: insured * factor, medicare: medicare * factor)
    end
  end

  # `household_size` is the people on the tax return, with those the plan
  # doesn't know of; nil for the ones it does.
  def initialize(taxes:, inflation_rate: 0, household_size: nil)
    @taxes = taxes
    @inflation = 1 + inflation_rate.to_f
    @household_size = household_size
  end

  def with_taxes(taxes)
    self.class.new(taxes: taxes, inflation_rate: @inflation - 1, household_size: @household_size)
  end

  # A RetirementPlan::Taxes::Bill with only these in it. `before` is the income
  # of LOOKBACK years ago as RetirementPlan::Taxes#returned has it, nil in a
  # plan's first years, which go by their own.
  def bill(year, income, coverage, before: nil)
    returned = @taxes.returned(year, income)
    RetirementPlan::Taxes::Bill.zero.with(surcharge: surcharge(year, before || returned, returned, coverage).round(2).to_d,
                                          subsidy: subsidy(year, returned, coverage).round(2).to_d)
  end

  # Whether a year's income will count for anyone's surcharge, by age: a strategy
  # can aim for one without Medicare among the plan's lines.
  def surcharge_ahead?(year)
    @taxes.oldest_in(year + LOOKBACK) >= MEDICARE_AGE
  end

  # How much more income a year has room for under what a strategy says of
  # health insurance, or `as: :gain` more in gains. The lowest counts. A limit
  # is left out in years it doesn't matter to, and a target never is.
  def room(year, income, coverage, strategy, partner_share: 0.5, as: :income)
    rooms = []
    if strategy.target == :subsidy || (strategy.subsidy_limit && coverage&.premium&.positive?)
      size = household(@taxes.returned(year, income).size)
      rooms << @taxes.income_room(year, income, top: poverty(year, size) * strategy.subsidy_limit / 100, partner_share: partner_share, benefits: true, as: as)
    end
    if strategy.target == :surcharge || (strategy.surcharge_tier && coverage&.medicare_ahead)
      rooms << @taxes.income_room(year, income, top: surcharge_from(year + LOOKBACK, strategy.surcharge_tier), partner_share: partner_share, as: as)
    end
    rooms.min || Float::INFINITY
  end

  private
    # Everyone old enough pays it, by the income of the return they are on.
    def surcharge(year, before, now, coverage)
      return 0.0 unless coverage.medicare.positive?

      before.zip(now).sum do |judged, filed|
        tier = MEDICARE[:surcharges].each_index.select { |index| judged.income > surcharge_from(year, index) + ROUNDING }.last or next 0.0
        MEDICARE[:surcharges][tier].last * level(year, MEDICARE[:year]) * 12 * filed.ages.count { |age| age >= MEDICARE_AGE } * coverage.medicare.to_f
      end
    end

    def surcharge_from(year, tier)
      MEDICARE[:surcharges][tier][@taxes.couple? ? 1 : 0] * level(year, MEDICARE[:year])
    end

    # What the premium comes to above the share of its income a household is
    # expected to pay. The premium is taken as the one the subsidy goes by.
    def subsidy(year, returned, coverage)
      return 0.0 unless coverage.premium.positive?

      premium = coverage.premium.to_f / returned.size
      poverty = poverty(year, household(returned.size))
      returned.sum do |filed|
        counted = filed.income + filed.untaxed_benefits
        next 0.0 if counted > poverty * MARKETPLACE[:limit] / 100 + ROUNDING || counted < poverty * subsidy_from(year) / 100 - ROUNDING

        (premium - [ counted, 0 ].max * expected_share(counted / poverty * 100) * coverage.insured.to_f).clamp(0.0, premium)
      end
    end

    # The percent of the poverty level a subsidy starts at: the level itself, or
    # where a state's Medicaid for adults ends. Who is turned down for Medicaid
    # over its work requirement gets no subsidy either.
    def subsidy_from(year)
      state = @taxes.state_in(year)
      state.nil? || MARKETPLACE[:medicaid][:not_expanded].include?(state.to_s) ? MARKETPLACE[:from] : MARKETPLACE[:medicaid][:upto]
    end

    def expected_share(percent)
      bands = MARKETPLACE[:expected]
      index = bands.rindex { |from, _, _| percent >= from } || 0
      from, first, last = bands[index]
      upto = bands[index + 1]&.first || MARKETPLACE[:limit]
      (first + (last - first) * [ (percent - from).to_f / (upto - from), 0 ].max.clamp(0, 1)) / 100
    end

    # On each return, when a couple files apart.
    def household(returns)
      ((@household_size || @taxes.people) / returns.to_f).ceil
    end

    def poverty(year, size)
      first_person, each_further = MARKETPLACE[:poverty].fetch(@taxes.state_in(year), MARKETPLACE[:poverty][:usual])
      (first_person + each_further * (size - 1)) * level(year, MARKETPLACE[:year])
    end

    def level(year, table_year)
      year > table_year ? @inflation**(year - table_year) : 1.0
    end
end
