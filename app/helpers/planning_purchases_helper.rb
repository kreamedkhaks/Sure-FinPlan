module PlanningPurchasesHelper
  PURCHASE_STEPS = { purchase: "shopping-cart", financing: "hand-coins", usage: "house", change: "trending-up", taxes: "landmark",
                     expenses: "receipt", sale: "tag", recurrence: "repeat", more: "settings-2" }.freeze
  RealAssetChoice = Data.define(:key, :icon, :name, :hint)

  def asset_preset_path(asset, plan, owned)
    options = { plan_id: plan.id, preset: asset.key }
    owned ? new_planning_belonging_path(**options, kind: asset.owned_kind) : new_planning_purchase_path(**options)
  end

  def purchase_steps(purchase)
    purchase.asset_kind == "home" ? PURCHASE_STEPS : PURCHASE_STEPS.except(:usage)
  end

  # The milestones still to come, whose months a purchase can copy.
  def purchase_marks(plan)
    # Resolve dates on the saved plan, excluding the unfinished purchase.
    plan = Current.user.retirement_plans.find(plan.id)
    moments = plan.milestone_moments(as_of: Date.current)
    marks = [ RetirementPlans::TimelineComponent::Mark.of(RetirementPlan::Timeline::RETIREMENT, moments[RetirementPlan::Timeline::RETIREMENT], name: t("planning.milestones.retirement"), icon: "tree-palm") ]
    marks += plan.custom_milestones.map { |milestone| RetirementPlans::TimelineComponent::Mark.of(milestone.id, moments[milestone.id], name: milestone.name, icon: milestone.icon) }
    marks.select { |mark| mark.year && Date.new(mark.year, mark.month || 1, 1) > Date.current }
  end

  # One setting on a line of its own, as everywhere else in the plan.
  def purchase_row(key, **options, &block)
    render RetirementPlans::PanelRowComponent.new(label: t("planning.purchases.form.#{key}"), hint: t("planning.purchases.form.help.#{key}"), **options), &block
  end

  # `unit` is :money, :percent or nil. A field left blank is sent as its data's
  # `blank`, or as nothing where the purchase can do without it.
  def purchase_number(form, key, unit: nil, value: form.object.public_send(key), min: 0, step: nil, max: nil, **options)
    value = number_with_precision(value, precision: 4, strip_insignificant_zeros: true, delimiter: "", locale: :en) if value.is_a?(Numeric)
    purchase_row(key, field: options[:id] || form.field_id(key), width: unit == :money ? :wide : :narrow, unit: ("%" if unit == :percent)) do
      render RetirementPlans::NumberFieldComponent.new(form: form, field: key, value: value, symbol: (Money::Currency.new(Current.family.currency).symbol if unit == :money),
                                                       step: step, min: min, max: max, **options)
    end
  end

  def purchase_switch(key, checked)
    purchase_row(key, field: "purchase_#{key}", width: :none) do
      render DS::Toggle.new(name: key == :rent ? "purchase[rent_enabled]" : "purchase_#{key}", id: "purchase_#{key}", checked: checked, data: { switch: key })
    end
  end

  # The ways to add to the plan's assets, for a chooser. Something owned becomes
  # an account, which not everyone in a family may add.
  def real_asset_choices
    choices = { owned: "house", future: "calendar-plus" }
    choices.delete(:owned) unless AccountPolicy.new(Current.user, Account).create?
    choices.map { |key, icon| RealAssetChoice.new(key: key, icon: icon, name: t("planning.real_assets.#{key}"), hint: t("planning.real_assets.#{key}_hint")) }
  end

  def planned_purchase_summary(purchase)
    schedule = purchase.schedule
    money = ->(amount) { Money.new(amount, Current.family.currency).format(precision: 0) }
    parts = [ t("planning.purchases.list.summary", date: stream_month(purchase.buy_on.year, purchase.buy_on.month), upfront: money.call(schedule.upfront)) ]
    parts << t("planning.purchases.list.payment", amount: money.call(schedule.payment)) if purchase.loan.positive?
    if purchase.sell_on
      parts << t("planning.purchases.list.sale", date: stream_month(purchase.sell_on.year, purchase.sell_on.month), amount: money.call(schedule.proceeds))
    end
    parts.join(" · ")
  end
end
