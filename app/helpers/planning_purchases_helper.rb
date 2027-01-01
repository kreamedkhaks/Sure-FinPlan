module PlanningPurchasesHelper
  PURCHASE_STEPS = { purchase: "shopping-cart", financing: "weight", usage: "house", change: "chart-line", taxes: "file-text",
                     expenses: "circle-dollar-sign", sale: "tag", recurrence: "repeat", more: "settings" }.freeze

  def asset_preset_path(asset, plan, owned)
    options = { plan_id: plan.id, preset: asset.key }
    owned ? new_planning_belonging_path(**options, kind: asset.owned_kind) : new_planning_purchase_path(**options)
  end

  def purchase_steps(purchase)
    purchase.asset_kind == "home" ? PURCHASE_STEPS : PURCHASE_STEPS.except(:usage)
  end

  def purchase_dates(plan)
    # Resolve dates on the saved plan, excluding the unfinished purchase.
    plan = Current.user.retirement_plans.find(plan.id)
    moments = plan.milestone_moments(as_of: Date.current)
    names = plan.custom_milestones.to_h { |mark| [ mark.id, mark.name ] }
    names[RetirementPlan::Timeline::RETIREMENT] = t("planning.milestones.retirement")
    names.filter_map do |key, name|
      moment = moments[key]
      next unless moment

      date = Date.new(moment.year, moment.month || 1, 1)
      [ name, date.strftime("%Y-%m") ] if date > Date.current
    end
  end

  def purchase_slider(purchase, key, max:, min: 0, step: 0.01, unit: :percent, limit: 100, value: purchase.public_send(key))
    tag.div(class: "py-5 [&_p]:text-[0.8125rem] [&_p]:mt-1 [&_label]:text-base [&_.h-11]:h-14 [&_.h-11]:rounded-xl [&>.grid]:grid-cols-[minmax(0,1fr)_40%] sm:[&>.grid]:grid-cols-2 [&_.col-span-2]:mt-3 [&_.col-span-2]:hidden focus-within:[&_.col-span-2]:block [@media(hover:none)]:[&_.col-span-2]:block") do
      render DS::SliderField.new(hint: t("planning.purchases.form.help.#{key}"), name: "purchase[#{key}]", label: t("planning.purchases.form.#{key}"),
        value: value.to_d, min: min, max: max, step: step, unit: unit, limit: limit, currency: Current.family.currency)
    end
  end

  def purchase_row(key, **opts, &block)
    render DS::SettingRow.new(label: t("planning.purchases.form.#{key}"), hint: t("planning.purchases.form.help.#{key}"),
      class: "py-5 min-h-24 max-sm:has-[select]:flex-col max-sm:has-[select]:items-stretch max-sm:has-[select]:[&>*]:w-full [&_p:first-child]:text-base [&_p:last-child]:text-[0.8125rem] [&_p:last-child]:mt-1 [&_p:last-child]:leading-5 [&>div:first-child]:grow", **opts), &block
  end

  def purchase_optional_amount(purchase, key, fallback, **opts)
    value = purchase.public_send(key)
    purchase_row(key) do |row|
      tag.div(class: "flex flex-col gap-2 w-2/5 sm:w-1/2 shrink-0") do
        options = [ [ t("planning.purchases.form.#{fallback}"), "auto" ], [ t("planning.purchases.form.custom"), "custom" ] ]
        safe_join([
          select_tag("#{key}_mode", options_for_select(options, value.present? ? "custom" : "auto"),
            class: "form-field h-14 rounded-xl", "aria-labelledby": row.label_id, data: { optional: key, action: "change->purchase#optional" }),
          number_field_tag("purchase[#{key}]", value, min: 0, step: 0.01, hidden: value.blank?, required: value.present?,
            class: "form-field h-14 rounded-xl text-right", "aria-labelledby": row.label_id, **opts)
        ])
      end
    end
  end

  def purchase_switch(key, checked)
    purchase_row(key) do |row|
      render DS::Toggle.new(name: key == :rent ? "purchase[rent_enabled]" : "purchase_#{key}", id: "purchase_#{key}", checked: checked, "aria-labelledby": row.label_id,
        data: { switch: key })
    end
  end

  def planned_purchase_summary(purchase)
    schedule = purchase.schedule
    money = ->(amount) { Money.new(amount, Current.family.currency).format }
    parts = [ t("planning.purchases.list.summary", date: l(purchase.buy_on, format: "%b %Y"),
      price: money.call(purchase.price), upfront: money.call(schedule.upfront)) ]
    parts << t("planning.purchases.list.payment", amount: money.call(schedule.payment)) if purchase.loan.positive?
    if purchase.sell_on
      parts << t("planning.purchases.list.sale", date: l(purchase.sell_on, format: "%b %Y"), amount: money.call(schedule.proceeds))
    end
    parts.join(" · ")
  end
end
