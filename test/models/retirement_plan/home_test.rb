require "test_helper"

class RetirementPlan::HomeTest < ActiveSupport::TestCase
  AS_OF = Date.new(2026, 1, 1)

  setup do
    travel_to AS_OF
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).destroy_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1986, end_age: 90, retirement_date: Date.new(2046, 1, 1), inflation_rate: "0.02",
                                   streams_seeded_on: AS_OF, own_income: true)
    @account = accounts(:property)
  end

  test "a home starts from what one of its value usually costs, by state" do
    assert_equal [ 0.89, 0.5, 1, nil ], RetirementPlan::Home::COSTS.map { |cost| home.public_send(cost) }
    assert_equal [ "percent" ], RetirementPlan::Home::COSTS.map { |cost| home.public_send("#{cost}_unit") }.uniq

    @plan.update!(tax_state: "NJ")
    assert_equal BigDecimal("1.52"), home.property_tax
    assert_in_delta 550_000 * 0.0152 / 12, home.month_of("property_tax"), 0.001

    @account.update!(subtype: "plot")
    assert_nil home.property_tax
  end

  test "saving makes its costs expenses, and a blank one takes its away" do
    assert home(property_tax: "500", insurance: "200", upkeep: "", association: "0").save

    assert_equal({ "property_tax" => 6_000, "insurance" => 2_400 }, costs)
    assert_equal [ [ @account.id, "seeded_home", "USD" ] ], @plan.streams.map { |line| [ line.account_id, line.source, line.currency ] }.uniq
    # A home whose costs are set is no longer offered usual ones.
    assert_nil home.upkeep

    assert home(property_tax: "", insurance: "200", association: "90").save
    assert_equal({ "insurance" => 2_400, "association" => 1_080 }, costs)
  end

  test "a cost saved as it was shown keeps the day it was entered" do
    home(property_tax: "500", insurance: "200", upkeep: "").save

    travel_to Date.new(2027, 1, 1)
    assert home(property_tax: "500", insurance: "250").save
    assert_equal [ [ "insurance", 2027 ], [ "property_tax", 2026 ] ], @plan.streams.map { |line| [ line.home_cost, line.valued_on.year ] }.sort
  end

  test "a percent changes with its value, by its own rate or the one for all property" do
    assert home(property_tax: "1.2", property_tax_unit: "percent", insurance: "", upkeep: "").save
    assert_equal [ 6_600, 0 ], [ simulated.annual_amount, simulated.growth_rate ]

    @plan.update!(property_growth_rate: "0.05")
    assert_equal BigDecimal("0.03"), simulated.growth_rate

    assert home(growth_rate_percent: "-1").save
    assert_equal BigDecimal("-0.03"), simulated.growth_rate

    assert home(growth_rate_percent: "").save
    assert_equal [ BigDecimal("0.03"), 0 ], [ simulated.growth_rate, @plan.account_settings.count ]

    @account.update!(balance: 600_000)
    assert_equal [ 7_200, 600, BigDecimal("1.2") ], [ simulated.annual_amount, @plan.streams.reload.sole.amount, home.property_tax ]
  end

  test "an amount keeps up with inflation, whatever the home does" do
    assert home(property_tax: "500", insurance: "", upkeep: "", growth_rate_percent: "9").save
    @account.update!(balance: 600_000)

    assert_equal [ 6_000, 0 ], [ simulated.annual_amount, simulated.growth_rate ]
  end

  test "a cost goes from a percent to an amount and back" do
    assert home(property_tax: "1.2", property_tax_unit: "percent").save
    assert home(property_tax: "1.2", property_tax_unit: "money").save
    assert_equal [ BigDecimal("1.2"), "money" ], [ home.property_tax, home.property_tax_unit ]

    assert home(property_tax: "1.2", property_tax_unit: "percent").save
    assert_equal [ BigDecimal("1.2"), "percent" ], [ home.property_tax, home.property_tax_unit ]
    assert_not home(property_tax: "101", property_tax_unit: "percent").save
  end

  test "a home without a value takes amounts only" do
    @account.update!(balance: 0)

    assert home(property_tax: "500", property_tax_unit: "percent").save
    assert_equal [ 500, "money" ], [ home.property_tax, home.property_tax_unit ]
  end

  test "another amount typed over a percent takes its place" do
    assert home(property_tax: "0.89", property_tax_unit: "percent", insurance: "", upkeep: "").save
    @account.update!(balance: 600_000)
    line = @plan.streams.reload.sole

    line.update!(name: "County tax", amount: line.amount.to_s, amount_period: "month")
    assert_equal BigDecimal("0.0089"), line.reload.home_rate

    line.update!(amount: "500", amount_period: "month")
    assert_equal [ nil, 6_000 ], [ line.reload.home_rate, line.annual_amount ]
  end

  test "its own rate moves net worth, and milestones with it" do
    @plan.streams.create!(kind: "expense", name: "Food", annual_amount: 100)
    before = net_worth(2030)
    assert home(growth_rate_percent: "10", property_tax: "", insurance: "", upkeep: "").save

    assert_in_delta 550_000 * ((1.1 / 1.02)**5 - 1), net_worth(2030) - before, 1
    wealth = RetirementPlan.find(@plan.id).send(:wealth_as_of, AS_OF).other
    assert_in_delta 550_000 * ((1.1 / 1.02)**5 - 1), wealth[RetirementPlan::Timeline.month_at(2030, 12)] - wealth[:today] + vehicle_loss, 1
  end

  test "expenses that look like its costs are replaced, unless kept" do
    upkeep, tax, food = [ "Home upkeep", "Property Tax", "Groceries" ].map { |name| @plan.streams.create!(kind: "expense", name: name, annual_amount: 100) }
    @plan.reload
    assert_equal [ upkeep, tax ].to_set, home.replaceable.to_set

    assert home(property_tax: "500", replaced_ids: [ "", tax.id, food.id ]).save
    assert_equal [ "Groceries", "Home upkeep", "Property tax", "Home insurance", "Repairs and upkeep" ].sort, @plan.streams.reload.map(&:name).sort
  end

  test "an expense it replaces gives its cost the amount, and one with nothing to take it over stays" do
    fees = @plan.streams.create!(kind: "expense", name: "HOA dues", annual_amount: 1_200)
    assert_equal [ 100, "money", [ fees.id ] ], [ home.association, home.association_unit, home.replaced_ids ]

    fees.update!(name: "Home upkeep")
    assert_equal [ 1, nil ], [ home.upkeep, home.association ]

    @account.update!(subtype: "plot")
    assert_equal [ nil, [] ], [ home.upkeep, home.replaced_ids ]

    fees.update!(end_year: 2030)
    assert_empty home.replaceable
  end

  test "a bad amount or rate saves nothing" do
    bad = home(property_tax: "lots", insurance: "-5", growth_rate_percent: "most")

    assert_not bad.save
    assert_equal %i[growth_rate_percent insurance property_tax], bad.errors.attribute_names.sort
    assert_equal "lots", bad.property_tax
    assert_empty @plan.streams.reload
  end

  test "a plan on tracked spending is suggested only what goes through the mortgage" do
    @plan.update!(own_income: false)
    repayment = { currency: "USD", annual_amount: 2_500 * 12 }
    RetirementPlan.any_instance.stubs(:loan_lines).returns([ repayment ])
    RetirementPlan.any_instance.stubs(:annual_living_costs).returns(24_000)
    RetirementPlan.any_instance.stubs(:annual_expenses).returns(24_000 + 2_900 * 12)
    assert_equal [ 0.56, 0.31, nil, nil ], RetirementPlan::Home::COSTS.map { |cost| home.public_send(cost) }

    assert home(property_tax: "256", insurance: "144").save
    plan = RetirementPlan.find(@plan.id)
    # Part of what they save now, and an expense once they stop working.
    assert_equal [ true ], plan.converted_streams(as_of: AS_OF).map(&:seeded).uniq
    assert_equal 24_000 + 400 * 12, plan.projection(as_of: AS_OF).annual_living_costs

    RetirementPlan.any_instance.stubs(:annual_expenses).returns(24_000 + 2_500 * 12)
    @plan.streams.destroy_all
    assert_nil home.property_tax
  end

  test "a What If has its own, and takes the plan's place with them" do
    home(property_tax: "500", growth_rate_percent: "4").save
    draft = RetirementPlan.find(@plan.id).start_what_if!
    assert RetirementPlan::Home.new(plan: draft, account: @account, as_of: AS_OF, property_tax: "700", property_tax_unit: "money", growth_rate_percent: "1").save
    assert_equal [ 500, BigDecimal("0.04") ], [ home.property_tax, RetirementPlan.find(@plan.id).home_growth_rate(@account.id) ]

    draft.keep_what_if!
    assert_equal [ 700, BigDecimal("0.01") ], [ home.property_tax, RetirementPlan.find(@plan.id).home_growth_rate(@account.id) ]
  end

  private
    # Costs given without a unit are amounts.
    def home(**answers)
      units = answers.keys.map(&:to_s).intersection(RetirementPlan::Home::COSTS).to_h { |cost| [ :"#{cost}_unit", "money" ] }
      answers = units.merge(answers)
      RetirementPlan::Home.new(plan: RetirementPlan.find(@plan.id), account: @account, as_of: AS_OF, **answers)
    end

    def costs
      @plan.streams.reload.to_h { |line| [ line.home_cost, line.annual_amount.to_i ] }
    end

    def simulated
      RetirementPlan.find(@plan.id).converted_streams(as_of: AS_OF).find { |line| line.kind == "expense" }
    end

    def net_worth(year)
      plan = RetirementPlan.find(@plan.id)
      net_worth = RetirementPlan::Outlook.new(plan, as_of: AS_OF).net_worth(balance_sheet: @user.family.balance_sheet(user: @user))
      net_worth.rows.find { |row| row.year == year }.property
    end

    def vehicle_loss
      vehicles = @user.family.accounts.visible.where(accountable_type: "Vehicle").sum(:balance)
      vehicles * (1 - 0.85**5)
    end
end
