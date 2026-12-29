require "test_helper"

class RetirementPlan::SetupTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @as_of = Date.new(2026, 3, 1)
  end

  test "the first setup makes the user's main plan with its own income and spending" do
    setup = build(incomes_attributes: { "0" => salary })

    assert setup.save, setup.errors.full_messages.to_sentence

    plan = @user.retirement_plans.sole
    assert plan.main?
    assert plan.own_income?
    assert_equal 1986, plan.birth_year
    assert_equal Date.new(2046, 1, 1), plan.retirement_date

    pay = plan.streams.find_by!(income_type: "salary")
    assert_equal 100_000, pay.annual_amount
    assert pay.end_at_retirement?
    assert_equal 36_000, plan.streams.find_by!(name: I18n.t("retirement_plans.streams.seeded.living_costs")).annual_amount
  end

  test "a later plan keeps the main one as it is and takes its assumptions and accounts" do
    main = RetirementPlan.create!(user: @user, birth_year: 1986, retirement_date: Date.new(2050, 1, 1), inflation_rate: 0.031, streams_seeded_on: @as_of)
    main.funding_links.create!(account: accounts(:depository))

    setup = build(name: "Earlier", incomes_attributes: { "0" => salary })
    assert_equal main.funding_money(as_of: @as_of), setup.plan.funding_money(as_of: @as_of)
    assert setup.save, setup.errors.full_messages.to_sentence

    plan = @user.retirement_plans.find_by!(name: "Earlier")
    assert_not plan.main?
    assert_equal 0.031.to_d, plan.inflation_rate
    assert_equal [ accounts(:depository).id ], plan.funding_links.map(&:account_id)
    assert_equal Date.new(2050, 1, 1), main.reload.retirement_date
    assert_empty main.streams
  end

  test "a later plan needs a name of its own" do
    RetirementPlan.create!(user: @user, birth_year: 1986, retirement_date: Date.new(2050, 1, 1), streams_seeded_on: @as_of).copy!(name: "Earlier")

    [ "", "Earlier" ].each do |name|
      setup = build(name: name, incomes_attributes: { "0" => salary })
      assert_no_difference("RetirementPlan.count") { assert_not setup.save }
      assert setup.errors.include?(:name)
    end
  end

  test "asks for an income, or to be told there is none" do
    setup = build
    assert_not setup.save
    assert setup.errors.of_kind?(:base, :no_income)

    setup = build(no_income: "1", incomes_attributes: { "0" => salary })
    assert setup.save
    assert_empty setup.plan.streams.reload.select(&:income?)
  end

  test "says which income is incomplete" do
    setup = build(incomes_attributes: { "0" => salary, "1" => salary.merge("income_type" => "bonus", "tax_rate_percent" => "") })

    assert_not setup.save
    assert_nil setup.incomes.first.messages
    assert setup.incomes.second.messages.any?
    assert_match I18n.t("retirement_plans.income_types.bonus"), setup.errors.full_messages.to_sentence
  end

  test "reads an age as when pay stops, a benefit starts and a single payment comes" do
    setup = build(incomes_attributes: {
      "0" => salary.merge("until_age" => "50"),
      "1" => { "income_type" => "social_security", "amount" => "2000", "amount_period" => "month", "tax_rate_percent" => "10", "from_age" => "67" },
      "2" => { "income_type" => "one_time", "amount" => "5000", "tax_rate_percent" => "0", "at_age" => "45" }
    })
    assert setup.save, setup.errors.full_messages.to_sentence

    pay, benefit, single = setup.plan.streams.first(3)
    assert_equal 1986 + 49, pay.end_year
    assert_equal 1986 + 67, benefit.start_year
    assert_equal 24_000, benefit.annual_amount
    assert_equal "one_off_income", single.kind
    assert_equal 1986 + 45, single.start_year
  end

  test "building the plan to show it saves nothing" do
    setup = build(incomes_attributes: { "0" => salary })

    assert_no_difference [ "RetirementPlan.count", "RetirementPlan::Stream.count" ] do
      assert setup.valid?
      outlook = RetirementPlan::Outlook.new(setup.plan, as_of: @as_of)
      assert outlook.simulation.rows.any?
      # 100,000 less a quarter in tax.
      assert_equal 75_000, setup.projection.annual_income
    end
  end

  private
    def build(**attributes)
      RetirementPlan::Setup.new(user: @user, as_of: @as_of, birth_year: 1986, retirement_age: 60, end_age: 90, monthly_spending: "3000", **attributes)
    end

    def salary
      { "income_type" => "salary", "earner" => "you", "amount" => "100000", "amount_period" => "year", "tax_rate_percent" => "25" }
    end
end
