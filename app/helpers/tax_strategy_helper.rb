# A tax strategy in words, and the choices for one with the income each stands
# for. `settings` is a Hash of RetirementPlan::TaxStrategies::STRATEGY_ATTRIBUTES.
module TaxStrategyHelper
  TARGET_ICONS = { "bracket" => "chart-no-axes-column-increasing", "surcharge" => "heart-pulse", "subsidy" => "hand-heart", "income" => "crosshair" }.freeze
  MODULE_ICONS = { "converts" => "arrow-left-right", "shields" => "shield", "harvests" => "sprout" }.freeze
  LIMIT_ICONS = { "gains" => "trending-up", "niit" => "arrow-up-to-line", "surcharge" => "heart-pulse", "subsidy" => "hand-heart" }.freeze

  # What it does and up to where: "Convert and shield to 12%".
  def tax_strategy_name(settings)
    modules = RetirementPlan::TaxStrategies::MODULES.select { |one| settings["strategy_#{one}"] }
    return t("tax_strategies.none") unless RetirementPlan::TaxStrategies.follows?(settings)

    t("tax_strategies.name", does: t("tax_strategies.does.#{modules.join("_")}"), target: strategy_target_text(settings))
  end

  # The ceiling it goes by: "to 12%".
  def strategy_target_text(settings)
    case target = settings["strategy_target"] || "bracket"
    when "bracket" then t("tax_strategies.to.bracket", rate: settings["strategy_bracket"])
    when "surcharge" then t("tax_strategies.to.surcharge", number: settings["strategy_surcharge_tier"] + 1)
    when "subsidy" then t("tax_strategies.to.subsidy", limit: settings["strategy_subsidy_limit"])
    when "income" then t("tax_strategies.to.#{target}", amount: planning_money(settings["strategy_income_target"]))
    end
  end

  # What sets it apart from others of the same name, a few words each: its
  # limits, its ages, its caps, and its withdrawal order where that isn't
  # `usual_order`.
  def strategy_chips(settings, plan:, usual_order: nil)
    [ *strategy_limits(settings), *strategy_ages(settings, plan: plan), *(withdrawal_order_text(settings["withdrawal_order"], plan) if usual_order && settings["withdrawal_order"] != usual_order) ]
  end

  # What one of its modules goes by: its target and limits, then the module's own
  # settings.
  def strategy_module_chips(settings, one, plan:)
    [ strategy_target_text(settings).upcase_first, *strategy_limits(settings), *strategy_ages(settings, plan: plan, keys: [ "strategy", one ]) ]
  end

  # Its #strategy_chips on one line; nil without any.
  def tax_strategy_details(settings, plan:, usual_order:)
    strategy_chips(settings, plan: plan, usual_order: usual_order).join(". ").presence
  end

  # The milestones its windows can follow.
  def strategy_marks(plan)
    @strategy_marks ||= marks_to_follow(plan, followed: plan.strategy_anchors.values)
  end

  # What the menu of one end of a window goes by: the years of the plan, and the
  # owner's age in them.
  def strategy_years(plan)
    return {} unless plan.birth_year

    # An age that has passed stays what it is.
    first = [ Date.current.year, *RetirementPlan::StrategyWindows::ENDS.values.flatten.filter_map { |name| plan.public_send(:"#{name}_year") } ].min
    last = [ first, plan.birth_year + RetirementPlan::TaxStrategies::OLDEST ].max
    { birth: [ plan.birth_year, nil ], from: Date.new(first, 1, 1), to: Date.new(last, 12, 1), slider: first..[ plan.birth_year + plan.end_age, first ].max }
  end

  def strategy_bracket_options(plan)
    brackets = RetirementPlan::Taxes::Tables::FEDERAL.fetch(strategy_filing(plan))[:brackets]
    brackets.each_cons(2).map { |(rate, _), (_, top)| [ t("tax_strategies.options.bracket", rate: rate, amount: planning_money(top)), rate ] }
  end

  def strategy_gains_options(plan)
    brackets = RetirementPlan::Taxes::Tables::FEDERAL.fetch(strategy_filing(plan))[:gains]
    brackets.each_cons(2).map { |(rate, _), (_, top)| [ t("tax_strategies.options.gains.#{rate}", amount: planning_money(top)), rate ] }
  end

  # Each surcharge by the income it starts above, with what those before it add
  # to a month.
  def strategy_surcharge_options(plan)
    surcharges = RetirementPlan::HealthCosts::MEDICARE[:surcharges]
    RetirementPlan::HealthCosts::SURCHARGE_TIERS.map do |tier|
      top = planning_money(surcharges[tier][strategy_filing(plan) == :joint ? 1 : 0])
      name = tier.zero? ? t("tax_strategies.options.no_surcharge", amount: top) : t("tax_strategies.options.surcharge", number: tier + 1, amount: top, adds: planning_money(surcharges[tier - 1].last))
      [ name, tier ]
    end
  end

  def strategy_subsidy_options
    RetirementPlan::HealthCosts::SUBSIDY_LIMITS.map { |limit| [ t("tax_strategies.options.subsidy.#{limit}"), limit ] }
  end

  # By what a common strategy goes by, or by the most it does.
  def common_strategy_icon(key)
    settings = RetirementPlan::CommonStrategies::ALL.fetch(key)
    return TARGET_ICONS.fetch("surcharge") if settings["strategy_target"] == "surcharge"

    MODULE_ICONS.fetch(settings["strategy_harvests"] ? "harvests" : settings["strategy_converts"] ? "converts" : "shields")
  end

  def goal_icon(goal)
    { "taxes" => "receipt", "estate" => "gift", "net_worth" => "trending-up", "rate" => "percent", "required" => "calendar-clock", "surcharges" => "heart-pulse", "health" => "hand-heart" }.fetch(goal)
  end

  private
    def strategy_limits(settings)
      target = settings["strategy_target"] || "bracket"
      gains, niit, surcharge, subsidy = settings.values_at("strategy_gains_limit", "strategy_avoids_niit", "strategy_surcharge_tier", "strategy_subsidy_limit")
      [
        (t("tax_strategies.chips.gains", rate: gains) if gains),
        (t("tax_strategies.chips.niit") if niit),
        (t("tax_strategies.chips.surcharge", number: surcharge + 1) if surcharge && target != "surcharge"),
        (t("tax_strategies.chips.subsidy", limit: subsidy) if subsidy && target != "subsidy")
      ].compact
    end

    def strategy_ages(settings, plan:, keys: [ "strategy", *RetirementPlan::TaxStrategies::MODULES ])
      { "strategy" => "strategy", **RetirementPlan::TaxStrategies::MODULE_PREFIXES }.slice(*keys).flat_map do |key, prefix|
        next [] unless key == "strategy" || settings["strategy_#{key}"]

        cap, accounts, gains = settings.values_at("#{prefix}_yearly_cap", "#{prefix}_account_ids", "#{prefix}_gains_limit")
        [ strategy_window(settings, key, prefix, plan), (t("tax_strategies.chips.#{key}.cap", amount: planning_money(cap)) if cap),
          (t("tax_strategies.chips.#{key}.accounts", count: accounts.size) if accounts.present?),
          (t("tax_strategies.chips.harvests.gains", rate: gains) if gains && key == "harvests") ].compact
      end
    end

    # "Converts from 60 to 70", or from and to what it follows.
    def strategy_window(settings, key, prefix, plan)
      ends = RetirementPlan::StrategyWindows::ENDS.fetch(prefix)
      followed = (settings["strategy_anchors"] || {}).slice(*ends).transform_values { |anchor| strategy_anchor_name(anchor, plan) }
      from, to = ends.map { |name| followed[name] || settings["#{name}_age"]&.then { |age| followed.any? ? t("tax_strategies.chips.age", age: age) : age } }
      range = { [ true, true ] => "between", [ true, false ] => "from", [ false, true ] => "until" }[[ from.present?, to.present? ]] or return
      range = "between_named" if range == "between" && key == "strategy" && followed.any?
      t("tax_strategies.chips.#{key}.#{range}", from: from, to: to)
    end

    def strategy_anchor_name(anchor, plan)
      return t("tax_strategies.chips.retirement") if anchor == RetirementPlan::Timeline::RETIREMENT

      plan.custom_milestones.find { |milestone| milestone.id == anchor }&.name
    end

    def strategy_filing(plan)
      plan.taxes(as_of: Date.current)&.couple? ? :joint : :single
    end

    def planning_money(amount)
      Money.new(amount.to_d.round, Current.family.currency).format(precision: 0)
    end
end
