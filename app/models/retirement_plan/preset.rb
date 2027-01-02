# What a line of the plan can be, such as travel or a pension: the group it is
# listed in, its icon, and how often and when it usually comes.
#
# `side` is :spending or :income. `frequency` is one of
# RetirementPlan::Stream::FREQUENCIES. `starts` and `ends` say when: nil for now
# or the end of the plan, :retirement, { age: 65 }, or { in_years: 3 }. Those in
# HIDDEN can be chosen for a line, and aren't offered when one is added.
RetirementPlan::Preset = Data.define(:key, :side, :group, :icon, :income_type, :frequency, :every_years, :starts, :ends) do
  def initialize(key:, side:, group:, icon:, income_type: nil, frequency: "month", every_years: nil, starts: nil, ends: nil)
    super
  end

  def name
    I18n.t("retirement_plans.presets.#{key}.name")
  end

  def hint
    I18n.t("retirement_plans.presets.#{key}.hint", default: "")
  end

  def offered?
    !key.in?(RetirementPlan::Preset::HIDDEN)
  end

  # Whether its name says nothing of the line, which then needs its own.
  def other?
    key.start_with?("other_") && key != "other_income"
  end

  # Fills in a new line, leaving its amount to the user but for insurance whose
  # usual price is known. `outlook` is of the plan without this line, for when
  # it retires.
  def apply(stream, outlook:)
    plan, as_of = outlook.plan, outlook.as_of
    stream.kind = side == :income ? "income" : "expense"
    stream.preset = key
    stream.name = name unless other?
    stream.income_type = income_type
    stream.frequency = frequency
    stream.every_years = every_years
    price(stream, plan, as_of)
    place(stream, :start, (starts unless over_by_retirement?(outlook)), plan, as_of)
    place(stream, :end, ends, plan, as_of)
    stream
  end

  # Whether it would run from retirement to an age reached by then. It runs from
  # now instead, as it can't end before it starts.
  def over_by_retirement?(outlook)
    return false unless starts == :retirement && ends in { age: age }

    retirement = outlook.plan.birth_year && outlook.retirement_day
    retirement.present? && retirement >= outlook.plan.month_of_age(age)
  end

  private
    def price(stream, plan, as_of)
      estimate = case key
      when "marketplace" then RetirementPlan::PremiumEstimate.new(plan, as_of: as_of).marketplace
      when "medicare" then RetirementPlan::PremiumEstimate.new(plan, as_of: as_of).medicare
      end or return

      stream.amount = estimate.monthly
      stream.growth_rate = estimate.growth_rate
    end

    # An age already reached is now.
    def place(stream, side, moment, plan, as_of)
      stream.public_send(:"#{side}_anchor=", (RetirementPlan::Timeline::RETIREMENT if moment == :retirement))
      date = case moment
      in { in_years: years } then Date.new(as_of.year + years, 1, 1)
      in { age: age } then plan.month_of_age(age) if plan.birth_year
      else nil
      end
      # Something that ends at an age has its last month before it.
      date = date.prev_month if date && side == :end && moment.key?(:age)
      date = (as_of if side == :end) if date && date <= as_of

      stream.public_send(:"#{side}_year=", date&.year)
      stream.public_send(:"#{side}_month=", (date.month if date && date.month != (side == :end && moment.key?(:age) ? 12 : 1)))
    end
end

class RetirementPlan::Preset
  # New bonuses belong to salary and home costs to the home. Existing
  # independent lines and custom categories remain available in the editor.
  HIDDEN = %w[bonus property_tax home_insurance association other_home other_family other_health other_lifestyle].freeze

  # In the order they are offered, by group.
  ALL = [
    { key: "living", side: :spending, group: :living, icon: "shopping-basket" },
    { key: "food", side: :spending, group: :living, icon: "utensils" },
    { key: "shopping", side: :spending, group: :living, icon: "shopping-bag" },
    { key: "utilities", side: :spending, group: :living, icon: "lightbulb" },
    { key: "subscriptions", side: :spending, group: :living, icon: "monitor-play" },
    { key: "personal_care", side: :spending, group: :living, icon: "scissors" },
    { key: "transport", side: :spending, group: :living, icon: "car" },
    { key: "insurance", side: :spending, group: :living, icon: "shield-check" },
    { key: "pets", side: :spending, group: :living, icon: "paw-print" },
    { key: "new_car", side: :spending, group: :living, icon: "car-front", frequency: "repeats", every_years: 10, starts: { in_years: 3 } },
    { key: "other_living", side: :spending, group: :living, icon: "tag" },
    { key: "rent", side: :spending, group: :home, icon: "key-round" },
    { key: "upkeep", side: :spending, group: :home, icon: "wrench", frequency: "year" },
    { key: "home_project", side: :spending, group: :home, icon: "hammer", frequency: "once", starts: { in_years: 3 } },
    { key: "property_tax", side: :spending, group: :home, icon: "receipt", frequency: "year" },
    { key: "home_insurance", side: :spending, group: :home, icon: "shield-check", frequency: "year" },
    { key: "association", side: :spending, group: :home, icon: "building" },
    { key: "other_home", side: :spending, group: :home, icon: "house" },
    { key: "childcare", side: :spending, group: :family, icon: "baby", ends: { in_years: 5 } },
    { key: "education", side: :spending, group: :family, icon: "graduation-cap", frequency: "year", starts: { in_years: 10 }, ends: { in_years: 14 } },
    { key: "family_support", side: :spending, group: :family, icon: "users" },
    { key: "other_family", side: :spending, group: :family, icon: "tag" },
    { key: "healthcare", side: :spending, group: :health, icon: "heart-pulse" },
    { key: "marketplace", side: :spending, group: :health, icon: "shield-plus", starts: :retirement, ends: { age: 65 } },
    { key: "medicare", side: :spending, group: :health, icon: "stethoscope", starts: { age: 65 } },
    { key: "long_term_care", side: :spending, group: :health, icon: "bed", frequency: "year", starts: { age: 85 } },
    { key: "other_health", side: :spending, group: :health, icon: "tag" },
    { key: "travel", side: :spending, group: :lifestyle, icon: "plane", frequency: "year" },
    { key: "giving", side: :spending, group: :lifestyle, icon: "hand-heart", frequency: "year" },
    { key: "hobbies", side: :spending, group: :lifestyle, icon: "palette" },
    { key: "wedding", side: :spending, group: :lifestyle, icon: "gem", frequency: "once", starts: { in_years: 3 } },
    { key: "other_lifestyle", side: :spending, group: :lifestyle, icon: "tag" },
    { key: "loan", side: :spending, group: :loans, icon: "hand-coins", ends: { in_years: 5 } },
    { key: "salary", side: :income, group: :work, icon: "briefcase", income_type: "salary", frequency: "year", ends: :retirement },
    { key: "bonus", side: :income, group: :work, icon: "trophy", income_type: "bonus", frequency: "year", ends: :retirement },
    { key: "side_work", side: :income, group: :work, icon: "store", income_type: "side_work", ends: :retirement },
    { key: "social_security", side: :income, group: :benefits, icon: "landmark", income_type: "social_security", starts: { age: 67 } },
    { key: "pension", side: :income, group: :benefits, icon: "piggy-bank", income_type: "pension", starts: :retirement },
    { key: "annuity", side: :income, group: :benefits, icon: "repeat", income_type: "pension", starts: :retirement },
    { key: "inheritance", side: :income, group: :windfalls, icon: "scroll-text", income_type: "other", frequency: "once", starts: { in_years: 10 } },
    { key: "gift", side: :income, group: :windfalls, icon: "gift", income_type: "other", frequency: "once", starts: { in_years: 3 } },
    { key: "rental", side: :income, group: :other_income, icon: "building-2", income_type: "other" },
    { key: "other_income", side: :income, group: :other_income, icon: "banknote", income_type: "other" }
  ].to_h { |preset| [ preset[:key], new(**preset) ] }.freeze
  KEYS = ALL.keys.freeze
  GROUPS = ALL.values.group_by(&:side).transform_values { |presets| presets.map(&:group).uniq }.freeze

  HOME_COSTS = { "property_tax" => "property_tax", "insurance" => "home_insurance", "upkeep" => "upkeep", "association" => "association" }.freeze

  # What a name says a line is, for one saved without a preset. The first match
  # counts, so the more exact ones come first.
  NAMES = [
    [ "other_home", /\bmortgage\b.*\brent\b|\brent\b.*\bmortgage\b/i ],
    [ "loan", /\b(loans?|mortgage|repayments?|debts?|credit cards?|(car|auto) payments?)\b/i ],
    [ "long_term_care", /\b(long.term care|nursing home|assisted living)\b/i ],
    [ "medicare", /\bmedicare\b/i ],
    [ "marketplace", /\b(marketplace|obamacare|aca)\b/i ],
    [ "healthcare", /\b(health(care)?|medical|dent(al|ist)|prescriptions?|doctors?|pharmacy|therapy)\b/i ],
    [ "childcare", /\b(child ?care|day ?care|nanny|babysit\w*|kids?|child(ren)?)\b/i ],
    [ "education", /\b(education|tuition|school|college|university|529)\b/i ],
    [ "pets", /\b(pets?|dogs?|cats?|vet)\b/i ],
    [ "wedding", /\bwedding\b/i ],
    [ "home_project", /\b(renovat\w*|remodel\w*|new (roof|kitchen|bathroom))\b/i ],
    [ "upkeep", /\b(upkeep|home (repairs?|maintenance))\b/i ],
    [ "rent", /\brent\b/i ],
    [ "insurance", /\binsurance\b/i ],
    [ "new_car", /\b(new|next|replace\w*) (car|vehicle|truck)\b/i ],
    [ "utilities", /\b(utilit(y|ies)|bills?|electric\w*|energy|water|internet|broadband|phones?|mobile)\b/i ],
    [ "transport", /\b(getting around|transport\w*|autos?|vehicles?|cars?|fuel|gas|transit|parking|commut\w*)\b/i ],
    [ "travel", /\b(travel\w*|trips?|vacations?|holidays?|flights?|hotels?)\b/i ],
    [ "giving", /\b(giving|charit\w*|donat\w*|tith\w*|gifts?)\b/i ],
    [ "hobbies", /\b(hobb\w*|fun|entertainment|sports?|fitness|gym|golf|clubs?)\b/i ],
    [ "subscriptions", /\b(subscriptions?|streaming|memberships?)\b/i ],
    [ "personal_care", /\b(personal care|hair\w*|beauty|salon|spa)\b/i ],
    [ "food", /\b(food|dining|grocer(y|ies)|restaurants?|eating out|meals?|coffee)\b/i ],
    [ "shopping", /\b(shopping|cloth(es|ing))\b/i ],
    [ "other_home", /\b(housing|house|home)\b/i ],
    [ "living", /\b(living|everyday|day.to.day|household|basics|essentials)\b/i ]
  ].freeze
  INCOME_NAMES = { "inheritance" => /\binherit\w*\b/i, "annuity" => /\bannuit\w*\b/i, "rental" => /\b(rent|rental|tenants?)\b/i }.freeze

  class << self
    def find(key)
      ALL[key]
    end

    # Those that are pay from work.
    def work_keys
      ALL.values.select { |preset| preset.income_type.in?(RetirementPlan::Stream::WORK_TYPES) }.map(&:key)
    end

    # Those of one side in their groups.
    def grouped(side)
      ALL.values.select { |preset| preset.side == side }.group_by(&:group)
    end

    # What a line is: as chosen, while that still fits its type, or by its type
    # and name.
    def for(stream)
      side = stream.taxed? ? :income : :spending
      chosen = find(stream.preset)
      return chosen if chosen&.side == side && (!stream.income? || chosen.income_type == stream.income_type)

      find(side == :income ? income_key(stream) : spending_key(stream))
    end

    private
      def income_key(stream)
        named = INCOME_NAMES.find { |_, pattern| stream.name.to_s.match?(pattern) }&.first
        return named == "inheritance" ? named : "gift" unless stream.income?
        return named || "pension" if stream.income_type == "pension" && named.in?([ nil, "annuity" ])

        case stream.income_type
        when "other", nil then named == "rental" ? "rental" : "other_income"
        else stream.income_type
        end
      end

      def spending_key(stream)
        return "loan" if stream.repayment?
        return HOME_COSTS.fetch(stream.home_cost) if stream.home_cost
        return "living" if stream.source == "seeded_living_costs"

        cost = RetirementPlan::HomeCosts.named(stream.name)
        return HOME_COSTS.fetch(cost) if cost

        NAMES.find { |_, pattern| stream.name.to_s.match?(pattern) }&.first || "other_living"
      end
  end
end
