require "test_helper"

# What a plan buys, sells and replaces with a milestone: where that puts it, and
# what becomes of it as the milestone moves, passes, is never reached or goes.
class RetirementPlan::PurchaseMilestonesTest < ActiveSupport::TestCase
  setup do
    travel_to Date.new(2027, 3, 15)
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1980, end_age: 90, retirement_date: Date.new(2045, 1, 1), own_income: true, streams_seeded_on: Date.current)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000)
    @move = create_milestone("Move", year: 2030, month: 5)
    @leave = create_milestone("Leave", year: 2035, month: 2)
  end

  test "a purchase and its sale move with their milestones" do
    home = create_purchase(buy_anchor: @move.id, sell_anchor: @leave.id)
    assert_equal [ nil, nil ], [ home.buy_on, home.sell_on ]
    assert_equal [ [ Date.new(2030, 5, 1), Date.new(2035, 2, 1) ] ], dates
    assert_equal [ 0, 100_000 ], [ 2029, 2034 ].map { |year| property_in(year) }

    move(@move, year: 2032, month: 9)
    move(@leave, year: 2040, month: 1)
    assert_equal [ [ Date.new(2032, 9, 1), Date.new(2040, 1, 1) ] ], dates
    assert_equal [ 0, 100_000, 100_000, 0 ], [ 2031, 2032, 2039, 2040 ].map { |year| property_in(year) }
  end

  test "it comes to the same as the dates its milestones have" do
    home = create_purchase(buy_anchor: @move.id, sell_anchor: @leave.id, loan: 60_000, annual_cost: 1_200)
    linked = values
    home.update!(buy_anchor: nil, sell_anchor: nil, buy_on: Date.new(2030, 5, 1), sell_on: Date.new(2035, 2, 1))
    assert_equal linked, values
  end

  test "a purchase can follow retirement" do
    create_purchase(buy_anchor: "retirement")
    @plan.update!(retirement_date: Date.new(2041, 7, 1))
    assert_equal [ [ Date.new(2041, 7, 1), nil ] ], dates
  end

  test "replacements stop with a milestone" do
    create_purchase(buy_on: Date.new(2028, 1, 1), sell_on: Date.new(2030, 1, 1), repeat_gap: 0, repeat_until_anchor: @leave.id)
    assert_equal [ 2028, 2030, 2032, 2034 ], dates.map { |bought, _| bought.year }

    move(@leave, year: 2031, month: 2)
    assert_equal [ 2028, 2030 ], dates.map { |bought, _| bought.year }
  end

  test "a milestone that goes by money takes what is bought with it along, and counts it after" do
    rich = create_milestone("Rich", subject: "metric", metric: "net_worth", operator: "reaches", target: "future", amount: 3_000_000)
    @plan.streams.create!(kind: "one_off_income", name: "Gift", annual_amount: 5_000_000, start_year: 2033, indexed: false)
    create_purchase(buy_anchor: rich.id, closing_cost: 1_000)
    moment = moments[rich.id]
    assert_equal 2033, moment.year
    assert_equal [ RetirementPlan::Timeline.month_at(*dates.first.first.then { |date| [ date.year, date.month ] }) ], [ moment.from ]

    owed = create_milestone("Owing", subject: "metric", metric: "debt", operator: "exceeds", target: "future", amount: 3_000_000)
    assert_nil moments[owed.id]
    create_purchase(name: "Loan", buy_anchor: @move.id, price: 5_000_000, loan: 4_500_000)
    assert_equal 2030, moments[owed.id].year
  end

  test "one whose milestone is already behind is bought next month, and paid for" do
    create_purchase(buy_anchor: @move.id)
    move(@move, year: 2020, month: 1)

    assert_equal [ [ Date.new(2027, 4, 1), nil ] ], dates
    assert_equal 100_000, outlook.simulation.instance_variable_get(:@streams).select { |line| line.kind == "one_off" }.sum(&:annual_amount)
  end

  test "one whose milestone is never reached or switched off isn't bought, and isn't sold" do
    create_purchase(buy_anchor: @move.id)
    create_purchase(name: "Car", kind: "vehicle", buy_on: Date.new(2028, 1, 1), sell_anchor: @leave.id)
    move(@move, year: 2150)
    @leave.update!(active: false)

    assert_equal [ [ Date.new(2028, 1, 1), nil ] ], dates
  end

  test "a sale that its milestone moves ahead of the purchase doesn't happen" do
    create_purchase(buy_anchor: @move.id, sell_anchor: @leave.id)
    move(@leave, year: 2029)
    assert_equal [ [ Date.new(2030, 5, 1), nil ] ], dates
  end

  test "a sale is refused where it wouldn't come after the purchase" do
    [ { buy_anchor: @leave.id, sell_anchor: @move.id }, { buy_anchor: @move.id, sell_anchor: @move.id }, { buy_anchor: @move.id, sell_on: Date.new(2030, 5, 1) } ].each do |chosen|
      purchase = build_purchase(**chosen)
      assert_not purchase.save
      assert purchase.errors.of_kind?(:sell_on, :not_after)
    end
  end

  test "only a milestone of the same plan can be followed" do
    other = @plan.copy!(name: "Other")
    purchase = build_purchase(buy_anchor: other.custom_milestones.first.id)
    assert_not purchase.valid?
    assert purchase.errors.of_kind?(:buy_on, :not_in_plan)
  end

  test "deleting a milestone leaves the dates it had" do
    home = create_purchase(buy_anchor: @move.id, sell_anchor: @leave.id, selling_cost: 500, repeat_gap: 1, repeat_until_anchor: @leave.id)
    before = values

    assert_equal [ [ "Home" ], [ "Home" ] ], @leave.tied_names.values_at(:selling, :replacing)
    [ @move, @leave ].each { |milestone| assert milestone.remove(moments), milestone.errors.full_messages.to_sentence }
    home.reload
    assert_equal [ nil, nil, nil ], [ home.buy_anchor, home.sell_anchor, home.repeat_until_anchor ]
    assert_equal [ Date.new(2030, 5, 1), Date.new(2035, 2, 1), 2035 ], [ home.buy_on, home.sell_on, home.repeat_until ]
    assert_equal before, values
  end

  test "deleting a milestone keeps the plan as it is when its dates no longer work" do
    home = create_purchase(buy_anchor: @move.id, sell_anchor: @leave.id, selling_cost: 500, broker_fee: 5)
    move(@move, year: 2020)
    move(@leave, year: 2021)
    before = values

    assert @leave.reload.remove(moments)
    assert_equal [ nil, 0 ], [ home.reload.sell_on, home.selling_cost ]
    assert @move.reload.remove(moments)
    assert_equal Date.new(2027, 4, 1), home.reload.buy_on
    assert_equal before, values
  end

  test "a milestone never reached stays while something waits to be bought with it" do
    create_purchase(buy_anchor: @move.id)
    move(@move, year: 2150)

    assert_not @move.reload.remove(moments)
    assert_match "Home", @move.errors.full_messages.to_sentence
  end

  test "a copy follows its own milestones, and so does a draft that is kept" do
    create_purchase(buy_anchor: @move.id, sell_anchor: "retirement", repeat_gap: 0, repeat_until_anchor: @leave.id)
    copy = @plan.copy!(name: "Copy")
    own = copy.custom_milestones.index_by(&:name)
    assert_equal [ own["Move"].id, "retirement", own["Leave"].id ], copy.purchases.sole.then { |one| [ one.buy_anchor, one.sell_anchor, one.repeat_until_anchor ] }

    draft = @plan.start_what_if!
    move(draft.custom_milestones.find_by!(name: "Move"), year: 2031)
    draft.keep_what_if!
    assert_equal Date.new(2031, 1, 1), dates.first.first
  end

  test "a plan goes with its purchases and the milestones they follow" do
    create_purchase(buy_anchor: @move.id)
    @plan.reload.destroy!
    assert_not RetirementPlan::Milestone.exists?(@move.id)
  end

  test "following a milestone runs the simulated markets again" do
    key = -> { RetirementPlan::MonteCarloCache.key(RetirementPlan.find(@plan.id), as_of: Date.current) }
    home = create_purchase(buy_on: Date.new(2030, 5, 1))
    keys = [ key.call ]
    home.update!(buy_anchor: @move.id)
    keys << key.call
    home.update!(sell_anchor: @leave.id)
    keys << key.call
    assert_equal keys, keys.uniq
  end

  test "simulated markets and a retirement still to be found take in what follows a milestone" do
    create_purchase(buy_anchor: "retirement")
    @plan.update!(mode: "fire")
    plan = RetirementPlan.find(@plan.id)
    assert_nothing_raised { plan.monte_carlo(as_of: Date.current)&.success_rate }
    assert_nothing_raised { plan.solve(as_of: Date.current) }
  end

  private
    def create_milestone(name, subject: "year", operator: "in", **criterion)
      milestone = @plan.custom_milestones.new(name: name)
      milestone.criteria.build(subject: subject, operator: operator, **criterion)
      milestone.save!
      milestone
    end

    def move(milestone, **date)
      milestone.criteria.first.update!(month: nil, **date)
    end

    def build_purchase(**fields)
      @plan.purchases.new(name: "Home", kind: "home", price: 100_000, growth: 0, **fields)
    end

    def create_purchase(**fields)
      build_purchase(**fields).tap(&:save!)
    end

    # A fresh plan each time: a plan remembers what it read.
    def outlook
      RetirementPlan::Outlook.new(RetirementPlan.find(@plan.id), as_of: Date.current)
    end

    def moments
      outlook.plan.milestone_moments(as_of: Date.current)
    end

    def dates
      one = outlook
      one.plan.purchase_schedules(as_of: one.as_of, moments: one.simulation.moments).map { |schedule| [ schedule.buy_on, schedule.sell_on ] }
    end

    def values
      outlook.simulation.rows.map(&:end_value)
    end

    # What the planned homes are worth at a year's end, before inflation.
    def property_in(year)
      one = outlook
      schedules = one.plan.purchase_schedules(as_of: one.as_of, moments: one.simulation.moments)
      schedules.select { |schedule| schedule.held_at?(Date.new(year, 12, 1)) }.sum(&:price)
    end
end
