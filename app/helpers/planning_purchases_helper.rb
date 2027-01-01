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

  # The milestones a purchase can follow: those not behind yet, and those it
  # follows already.
  def purchase_marks(plan, purchase)
    # Resolve dates on the saved plan, excluding the unfinished purchase.
    plan = Current.user.retirement_plans.find(plan.id)
    moments = plan.milestone_moments(as_of: Date.current)
    marks = [ RetirementPlans::TimelineComponent::Mark.of(RetirementPlan::Timeline::RETIREMENT, moments[RetirementPlan::Timeline::RETIREMENT], name: t("planning.milestones.retirement"), icon: "tree-palm") ]
    marks += plan.custom_milestones.map { |milestone| RetirementPlans::TimelineComponent::Mark.of(milestone.id, moments[milestone.id], name: milestone.name, icon: milestone.icon) }
    followed = [ purchase.buy_anchor, purchase.sell_anchor, purchase.repeat_until_anchor ]
    marks.select { |mark| mark.year.nil? || Date.new(mark.year, mark.month || 1, 1) > Date.current || mark.id.in?(followed) }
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

  # `moments` is when the plan's milestones happen.
  def planned_purchase_summary(purchase, moments, as_of:)
    schedule = purchase.schedule.settle(moments, earliest: RetirementPlan::PurchaseSchedule.earliest(as_of))
    return t("planning.purchases.list.waits", milestone: purchase_milestone(purchase, :buy)) if schedule.nil?

    money = ->(amount) { Money.new(amount, Current.family.currency).format(precision: 0) }
    parts = [ t("planning.purchases.list.summary", date: purchase_date(purchase, :buy, schedule.buy_on), upfront: money.call(schedule.upfront)) ]
    parts << t("planning.purchases.list.payment", amount: money.call(schedule.payment)) if purchase.loan.positive?
    if schedule.sell_on
      parts << t("planning.purchases.list.sale", date: purchase_date(purchase, :sell, schedule.sell_on), amount: money.call(schedule.proceeds))
    end
    parts.join(" · ")
  end

  # What a page warns of: a purchase whose time has come, which is counted twice
  # once it is in Everyday too, and a sale that comes too early to happen.
  def purchase_warnings(purchase, moments, as_of:)
    earliest = RetirementPlan::PurchaseSchedule.earliest(as_of)
    bought, sold = purchase.schedule.dates(moments, earliest: earliest)
    arrived = moments[purchase.buy_anchor]&.then { |moment| moment.from < RetirementPlan::Timeline.month_at(earliest.year, earliest.month) }

    warnings = []
    if arrived
      warnings << t("planning.purchases.due.arrived", name: purchase.name, milestone: purchase_milestone(purchase, :buy), date: stream_month(bought.year, bought.month))
    elsif purchase.buy_on && purchase.buy_on <= as_of
      warnings << t("planning.purchases.due.review", name: purchase.name)
    end
    warnings << t("planning.purchases.due.unsold", name: purchase.name) if purchase.schedule.linked? && bought && sold && sold <= bought
    warnings
  end

  private
    # The milestone one side of a purchase follows, by name.
    def purchase_milestone(purchase, side)
      purchase.public_send(:"#{side}_at_retirement") ? t("planning.milestones.retirement") : purchase.public_send(:"#{side}_milestone")&.name
    end

    def purchase_date(purchase, side, date)
      month = stream_month(date.year, date.month)
      milestone = purchase_milestone(purchase, side)
      milestone ? t("planning.purchases.list.with", date: month, milestone: milestone) : month
    end
end
