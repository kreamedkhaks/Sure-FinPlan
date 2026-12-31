require "test_helper"

# A user's several plans: copies, the chosen one, and What If drafts.
class RetirementPlan::VariantsTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1))
    @stream = @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000, valued_on: Date.new(2025, 3, 1))
    @plan.funding_links.create!(account: accounts(:investment))
  end

  test "a first plan is the main one, and a second main plan is refused" do
    assert @plan.main?
    assert_raises(ActiveRecord::RecordNotUnique) { RetirementPlan.create!(user: @user) }
  end

  test "a copy takes the settings, streams and funding accounts, and leaves the original alone" do
    copy = @plan.copy!(name: "Earlier")

    assert_not copy.main?
    assert_equal [ 1985, Date.new(2045, 1, 1) ], [ copy.birth_year, copy.retirement_date ]
    assert_equal [ [ "Living", 10_000, Date.new(2025, 3, 1) ] ], copy.streams.map { |s| [ s.name, s.annual_amount, s.valued_on ] }
    assert_equal [ accounts(:investment).id ], copy.funding_account_ids
    assert_equal [ [ @stream.id ], 1 ], [ @plan.streams.reload.ids, @plan.funding_links.reload.count ]
  end

  test "a copy takes what an income contributes, as contributions of its own" do
    pay = @plan.streams.create!(kind: "income", name: "Pay", income_type: "salary", annual_amount: 90_000, tax_rate: 0)
    pay.contributions.create!(own_rate_percent: 8, employer_rate_percent: 4, funding: "income", limit_kind: "custom", yearly_limit: 9_000)
    copied = @plan.reload.copy!(name: "Earlier").streams.find_by!(name: "Pay").contributions.sole

    assert_equal [ BigDecimal("0.08"), BigDecimal("0.04"), "income", "custom", 9_000 ], copied.values_at(:own_rate, :employer_rate, :funding, :limit_kind, :yearly_limit)
    assert_equal 1, pay.contributions.reload.count
  end

  test "a plan beside the main one needs a name of its own" do
    copy = @plan.copy!(name: " Earlier ")

    assert_equal "Earlier", copy.name
    assert_not copy.update(name: " ")
    assert_not RetirementPlan.new(user: @user, main: false, name: "Earlier").valid?
    assert RetirementPlan.new(user: users(:family_member), main: false, name: "Earlier").valid?
  end

  test "every plan shares the date of birth, and a What If changes only its own" do
    copy = @plan.copy!(name: "Earlier")
    copy.start_what_if!.update!(birth_year: 1970)
    assert_equal 1985, @plan.reload.birth_year

    copy.update!(birth_year: 1986, birth_month: 4)
    assert_equal [ 1986, 4 ], [ @plan.reload.birth_year, @plan.birth_month ]
  end

  test "the chosen plan falls back to the main one once deleted" do
    copy = @plan.copy!(name: "Earlier")
    @user.select_retirement_plan(copy)
    assert_equal copy, RetirementPlan.selected_for(@user)
    assert_equal @plan, RetirementPlan.for(@user)

    copy.destroy!
    assert_equal @plan, RetirementPlan.selected_for(@user)
  end

  test "another user's plan is never the chosen one" do
    other = RetirementPlan.create!(user: users(:family_member))
    @user.select_retirement_plan(RetirementPlan.new(id: other.id, main: false))

    assert_equal @plan, RetirementPlan.selected_for(@user)
  end

  test "starting a What If again returns the one that is open" do
    draft = @plan.start_what_if!
    draft.update!(end_age: 95)

    assert_equal draft, RetirementPlan.find(@plan.id).start_what_if!
    assert_equal 95, draft.reload.end_age
    assert_not_includes RetirementPlan.kept, draft
  end

  test "keeping a What If moves its settings, streams and accounts into the plan" do
    @plan.update!(name: "Mine")
    draft = @plan.start_what_if!
    draft.update!(end_age: 95)
    draft.streams.first.update!(annual_amount: 12_000)
    draft.streams.create!(kind: "income", name: "Pension", annual_amount: 5_000)
    draft.funding_links.destroy_all

    draft.keep_what_if!
    plan = RetirementPlan.find(@plan.id)

    assert_equal [ "Mine", true, 95 ], [ plan.name, plan.main?, plan.end_age ]
    assert_equal [ [ "Living", 12_000 ], [ "Pension", 5_000 ] ], plan.streams.order(:name).map { |s| [ s.name, s.annual_amount ] }
    assert_empty plan.funding_links
    assert_not RetirementPlan.exists?(draft.id)
  end

  test "a What If saved under a name is a plan of its own" do
    draft = @plan.start_what_if!

    assert_not draft.save_what_if_as("")
    assert draft.reload.save_what_if_as("Earlier")
    assert_equal [ false, false, "Earlier" ], [ draft.what_if?, draft.main?, draft.name ]
    assert_nil RetirementPlan.find(@plan.id).what_if
  end

  test "deleting a plan takes its What If" do
    copy = @plan.copy!(name: "Earlier")
    draft = copy.start_what_if!

    RetirementPlan.find(copy.id).destroy!
    assert_not RetirementPlan.exists?(draft.id)
  end

  test "an unchanged copy has the same chance of success" do
    assert_equal @plan.monte_carlo_seed, @plan.copy!(name: "Same").monte_carlo_seed
  end
end
