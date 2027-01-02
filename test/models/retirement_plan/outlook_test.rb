require "test_helper"

class RetirementPlan::OutlookTest < ActiveSupport::TestCase
  test "saved net worth is reused only for the same balance sheet and never for previews" do
    user = users(:family_admin)
    RetirementPlan.where(user: user).delete_all
    plan = RetirementPlan.create!(user: user, birth_year: Date.current.year - 40, retirement_date: 20.years.from_now.to_date)
    plan.streams.create!(kind: "expense", name: "Living", annual_amount: 100)
    outlook = RetirementPlan::Outlook.new(plan, as_of: Date.current)
    sheet = user.family.balance_sheet(user: user)
    saved = outlook.net_worth(balance_sheet: sheet)
    original = saved.today.total

    card = accounts(:credit_card)
    card.balance += 100
    preview = outlook.net_worth(balance_sheet: sheet, changed: card)
    assert_equal original - 100, preview.today.total
    assert_same saved, outlook.net_worth(balance_sheet: sheet)
    assert_equal original, saved.today.total
    refute_same saved, outlook.net_worth(balance_sheet: BalanceSheet.new(user.family, user: user))
  end
end
