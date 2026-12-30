require "test_helper"

class RetirementPlan::BracketTaxesTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @as_of = Date.new(2027, 1, 1)
  end

  test "a plan set up with a home works its tax out from the brackets" do
    plan = set_up(state: "OH", place: "OH/Columbus")

    assert plan.bracket_taxes?
    assert_equal [ "OH", "OH/Columbus" ], [ plan.tax_state, plan.tax_place ]
    simulation = plan.simulation(as_of: @as_of)
    tax = simulation.taxes_in(2027)
    assert_equal 2_500, tax.local.round
    assert_equal [ tax.federal, tax.payroll, tax.state ].map(&:positive?), [ true ] * 3
  end

  test "living in a city that taxes pay leaves less at the end" do
    without = set_up(state: "OH").simulation(as_of: @as_of).rows.last.end_value
    RetirementPlan.where(user: @user).destroy_all

    assert_operator set_up(state: "OH", place: "OH/Columbus").simulation(as_of: @as_of).rows.last.end_value, :<, without
  end

  test "a rate given in the setup is used as it is" do
    plan = set_up(state: "OH", place: "OH/Columbus", tax_rate_percent: "25")

    assert_not plan.bracket_taxes?
    assert_nil plan.simulation(as_of: @as_of).taxes_in(2027)
    assert_equal 0.25.to_d, plan.streams.find_by!(income_type: "salary").tax_rate
  end

  test "a later setup starts from where the main plan is taxed" do
    set_up(state: "OH", place: "OH/elsewhere", local_rate_percent: "1.5")
    setup = RetirementPlan::Setup.start(user: @user, as_of: @as_of)

    assert_equal [ "OH", "OH/elsewhere", 1.5.to_d, nil ], [ setup.state, setup.place, setup.local_rate_percent, setup.tax_rate_percent ]
  end

  test "an income can keep a rate of its own, and give it back" do
    plan = set_up(state: "TX")
    pay = plan.streams.find_by!(income_type: "salary")
    assert pay.taxed_by_bracket?
    assert_nil pay.chosen_tax_rate_percent

    pay.update!(chosen_tax_rate_percent: "10")
    assert_not pay.taxed_by_bracket?
    assert_nil pay.to_simulation_stream(currency: "USD", date: @as_of).treatment

    pay.update!(chosen_tax_rate_percent: "")
    assert pay.taxed_by_bracket?
  end

  test "a place in another state is dropped, and so is a rate that isn't needed" do
    plan = RetirementPlan.create!(user: @user, tax_by_bracket: true, tax_state: "IN", tax_place: "KY/Clark County", tax_local_rate_percent: "2")
    assert_equal [ nil, nil ], [ plan.tax_place, plan.tax_local_rate ]

    plan.update!(tax_place: "IN/Clark County")
    assert_equal "IN/Clark County", plan.tax_place
    assert_not plan.update(tax_state: "ZZ")
  end

  test "the tables are only for a family that uses the dollar" do
    @user.family.update!(currency: "EUR")
    assert_not RetirementPlan.new(user: @user, tax_by_bracket: true).bracket_taxes?
  end

  test "savings are split by how each account is taxed and add up to what funds the plan" do
    plan = RetirementPlan.create!(user: @user, tax_by_bracket: true)
    as_of = Date.current
    accounts(:investment).balances.create!(date: as_of, balance: 10_000, currency: "USD")
    mix = plan.savings_mix(as_of: as_of)
    assert_in_delta plan.projection(as_of: as_of).current_assets, mix.taxable + mix.deferred + mix.free, 0.01

    accounts(:investment).accountable.update!(subtype: "401k")
    moved = RetirementPlan.find(plan.id).savings_mix(as_of: as_of)
    assert_equal 10_000, moved.deferred
    assert_in_delta mix.taxable, moved.taxable + moved.deferred, 0.01
  end

  test "where someone lives is part of what a run is cached under" do
    plan = set_up(state: "OH")
    key = -> { RetirementPlan::MonteCarloCache.key(RetirementPlan.find(plan.id), as_of: @as_of) }
    before = key.call
    plan.update!(tax_place: "OH/Columbus")

    assert_not_equal before, key.call
  end

  private
    def set_up(**answers)
      setup = RetirementPlan::Setup.new(user: @user, as_of: @as_of, monthly_spending: "4000", **answers,
                                        you: { birth_year: 1987, salary: "100000", contribution_percent: "8", match_percent: "4", retirement_age: 65 })
      assert setup.save, setup.errors.full_messages.to_sentence
      RetirementPlan.find(setup.plan.id)
    end
end
