require "test_helper"

class RetirementPlan::InputsTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 6, 30), streams_seeded_on: Date.current)
  end

  test "a retirement age moves the date by whole years, and keeps its day" do
    apply(retirement_age: "57")
    assert_equal Date.new(2042, 6, 30), @plan.retirement_date

    @plan.retirement_date = Date.new(2048, 2, 29)
    apply(retirement_age: "60")
    assert_equal Date.new(2045, 2, 28), @plan.retirement_date
  end

  test "a retirement month starts on its first day" do
    apply(retirement_month: "9")
    assert_equal Date.new(2045, 9, 1), @plan.retirement_date
  end

  test "another year of birth keeps the age they retire at" do
    apply(birth_year: "1980")
    assert_equal [ 60, Date.new(2040, 6, 30) ], [ @plan.retirement_age, @plan.retirement_date ]
  end

  test "a retirement date given as one is taken as it is" do
    apply(birth_year: "1980", retirement_date: "2050-03-04")
    assert_equal Date.new(2050, 3, 4), @plan.retirement_date
  end

  test "a first retirement age needs a year of birth" do
    @plan.assign_attributes(birth_year: nil, retirement_date: nil)
    apply(retirement_age: "60")
    assert_nil @plan.retirement_date

    apply(birth_year: "1990", retirement_age: "60")
    assert_equal Date.new(2050, 1, 1), @plan.retirement_date
  end

  test "a line is changed in the amount it is paid in, and only where asked" do
    rent = @plan.streams.create!(kind: "expense", name: "Rent", amount: "1000", amount_period: "month")
    food = @plan.streams.create!(kind: "expense", name: "Food", annual_amount: 5_000)

    inputs = RetirementPlan::Inputs.new(@plan.reload, streams: { rent.id => { "amount" => "1500" }, "gone" => { "amount" => "1" } })
    assert inputs.save(as_of: Date.current)

    assert_equal [ 18_000, 5_000 ], [ rent.reload.annual_amount, food.reload.annual_amount ]
  end

  test "a line that can't be is named" do
    rent = @plan.streams.create!(kind: "expense", name: "Rent", annual_amount: 12_000)
    inputs = RetirementPlan::Inputs.new(@plan.reload, settings: { end_age: "95" }, streams: { rent.id => { "amount" => "0" } })

    assert_not inputs.save(as_of: Date.current)
    assert_match(/\ARent: /, inputs.error_messages.sole)
    assert_equal 90, @plan.reload.end_age
  end

  private
    def apply(**settings)
      RetirementPlan::Inputs.new(@plan, settings: settings).apply
    end
end
