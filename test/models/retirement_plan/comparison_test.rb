require "test_helper"

class RetirementPlan::ComparisonTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @as_of = Date.current
    @year = @as_of.year
    @plan = RetirementPlan.create!(user: @user, birth_year: @year - 40, end_age: 90, retirement_date: Date.new(@year + 20, 1, 1))
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 100)
  end

  test "an unchanged copy differs in nothing" do
    comparison = compare(@plan.copy!(name: "Same"))

    assert_equal [ 0, 0, 0 ], %i[retirement_year at_retirement at_end].map { |figure| comparison.difference(figure) }
    assert_equal [ 0 ], comparison.rows.map(&:difference).uniq
  end

  test "differences are the second plan's less the first's" do
    comparison = compare(@plan.copy!(name: "Earlier", retirement_date: Date.new(@year + 15, 1, 1)))

    assert_equal(-5, comparison.difference(:retirement_year))
    assert_equal [ 60, 55 ], [ comparison.first.retirement_age, comparison.second.retirement_age ]
    assert_equal comparison.second.at_end - comparison.first.at_end, comparison.difference(:at_end)
  end

  test "sets the estates, and what each plan pays in tax and penalties, side by side" do
    comparison = compare(@plan.copy!(name: "Generous", estate_admin_rate: 0.02))

    assert_equal comparison.first.outlook.estate(balance_sheet: @user.family.balance_sheet(user: @user)).net, comparison.first.net_estate
    assert_operator comparison.difference(:net_estate), :<, 0
    assert_nil comparison.difference(:taxes)
    assert_equal 0, comparison.difference(:penalties)
  end

  test "years only one plan reaches have no difference" do
    comparison = compare(@plan.copy!(name: "Longer", end_age: 92))

    assert_equal [ @year + 51, @year + 52 ], comparison.rows.select { |row| row.first.nil? }.map(&:year)
    assert_nil comparison.rows.last.difference
    assert_not_nil comparison.rows.last.second
  end

  test "a plan with nothing to project has no figures" do
    comparison = compare(@plan.copy!(name: "Unset", retirement_date: nil))

    assert_nil comparison.second.simulation
    assert_nil comparison.difference(:at_end)
    assert_equal 51, comparison.rows.size
  end

  private
    def compare(other)
      RetirementPlan::Comparison.new(@plan, other, balance_sheet: @user.family.balance_sheet(user: @user), as_of: @as_of)
    end
end
