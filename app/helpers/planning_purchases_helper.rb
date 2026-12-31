module PlanningPurchasesHelper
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
