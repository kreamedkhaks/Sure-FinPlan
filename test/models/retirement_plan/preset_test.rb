require "test_helper"

class RetirementPlan::PresetTest < ActiveSupport::TestCase
  AS_OF = Date.new(2026, 6, 15)

  setup do
    RetirementPlan.where(user: users(:family_admin)).delete_all
    @plan = RetirementPlan.create!(user: users(:family_admin), birth_year: 1986, birth_month: 9, streams_seeded_on: AS_OF)
  end

  test "each one makes a line that can be saved, and is that line's own" do
    saved = outlook
    RetirementPlan::Preset::ALL.each_value do |preset|
      stream = preset.apply(@plan.streams.new, outlook: saved)
      stream.assign_attributes(name: "Line", amount: "100", tax_rate_percent: ("20" if preset.side == :income))

      assert stream.save, "#{preset.key}: #{stream.errors.full_messages}"
      assert_equal preset, RetirementPlan::Preset.for(stream.reload)
      assert_equal [ preset.side == :income, preset.frequency ], [ stream.taxed?, stream.frequency ]
      assert preset.name.present?
    end
  end

  test "an age is the month it is reached in, and one already reached is now" do
    stream = line("social_security")
    assert_equal [ 2053, 9, nil ], [ stream.start_year, stream.start_month, stream.start_anchor ]

    @plan.birth_year = 1950
    stream = line("medicare")
    assert_equal [ nil, nil ], [ stream.start_year, stream.start_month ]
  end

  test "marketplace insurance runs from retirement to the month before Medicare, at an estimated price" do
    stream = line("marketplace")
    assert_equal [ RetirementPlan::Timeline::RETIREMENT, 2051, 8 ], [ stream.start_anchor, stream.end_year, stream.end_month ]
    assert_equal RetirementPlan::PremiumEstimate.new(@plan, as_of: AS_OF).marketplace.monthly, stream.amount.to_i
    assert_operator stream.growth_rate, :>, 0

    @plan.birth_month = 1
    stream = line("marketplace")
    assert_equal [ 2050, nil ], [ stream.end_year, stream.end_month ]
  end

  test "marketplace insurance runs from now when Medicare has started by retirement" do
    @plan.update!(retirement_date: Date.new(2051, 8, 31))
    assert_equal RetirementPlan::Timeline::RETIREMENT, marketplace.start_anchor

    [ Date.new(2051, 9, 1), Date.new(2060, 1, 1) ].each do |date|
      @plan.update!(retirement_date: date)
      assert_equal [ nil, nil, 2051, 8 ], [ marketplace.start_anchor, marketplace.start_year, marketplace.end_year, marketplace.end_month ]
    end
  end

  test "a plan that retires as early as it can goes by the day it does" do
    @plan.update!(mode: "fire")
    { Date.new(2045, 3, 1) => RetirementPlan::Timeline::RETIREMENT, Date.new(2055, 3, 1) => nil }.each do |day, anchor|
      RetirementPlan::Outlook.any_instance.stubs(:retirement_day).returns(day)
      assert_equal [ anchor ], [ line("marketplace").start_anchor ]
    end
  end

  test "marketplace insurance ends this year for someone on Medicare already" do
    @plan.update!(birth_year: 1950, retirement_date: Date.new(2030, 1, 1))
    assert_equal [ nil, nil, 2026, 6 ], [ marketplace.start_anchor, marketplace.start_year, marketplace.end_year, marketplace.end_month ]
  end

  test "a line without one goes by its type, then its name" do
    {
      { kind: "expense", name: "Groceries" } => "food", { kind: "expense", name: "Family trips" } => "travel", { kind: "expense", name: "Car insurance" } => "insurance",
      { kind: "one_off", name: "Next car" } => "new_car", { kind: "expense", name: "HOA" } => "association", { kind: "expense", name: "Tuition", source: "seeded_loan" } => "loan",
      { kind: "expense", name: "Tax", source: "seeded_home", home_cost: "property_tax" } => "property_tax",
      { kind: "income", income_type: "bonus", name: "Rent" } => "bonus", { kind: "income", income_type: "other", name: "Rent from the flat" } => "rental",
      { kind: "income", income_type: "pension", name: "My annuity" } => "annuity", { kind: "one_off_income", name: "Money from Sam" } => "gift"
    }.each { |line, key| assert_equal key, RetirementPlan::Preset.for(RetirementPlan::Stream.new(line)).key, line[:name] }
  end

  test "an expense named after a spending category gets its own icon" do
    { "Food & Dining" => "food", "Food & Drink" => "food", "Housing" => "other_home", "Mortgage / Rent" => "other_home", "Mortgage" => "loan", "Rent" => "rent", "Shopping" => "shopping",
      "Bills & Utilities" => "utilities", "Gas & Electric" => "utilities", "Auto & Transport" => "transport", "Transportation" => "transport", "Entertainment" => "hobbies",
      "Sports & Fitness" => "hobbies", "Personal Care" => "personal_care", "Subscriptions" => "subscriptions", "Home Improvement" => "upkeep", "Gifts & Donations" => "giving",
      "Loan Payments" => "loan", "Pet food" => "pets", "Living costs" => "living", "Miscellaneous" => "other_living"
    }.each do |name, key|
      stream = RetirementPlan::Stream.new(kind: "expense", name: name)
      assert_equal key, RetirementPlan::Preset.for(stream).key, name
      assert_nil stream.preset
    end
  end

  test "a type changed since outweighs the preset" do
    stream = RetirementPlan::Stream.new(kind: "income", income_type: "pension", preset: "salary", name: "Pay")
    assert_equal "pension", RetirementPlan::Preset.for(stream).key
  end

  test "how often a line is paid decides its kind, on the side it is on" do
    stream = @plan.streams.create!(kind: "expense", name: "Trips", amount: "100", amount_period: "month")
    assert_equal "month", stream.frequency

    assert_not stream.update(frequency: "repeats")
    assert_equal "repeats", stream.frequency
    assert stream.update(frequency: "repeats", every_years: 4, amount: "900", start_year: 2030)
    assert_equal [ "one_off", 4, 900 ], [ stream.kind, stream.every_years, stream.annual_amount ]
    assert stream.update(frequency: "once")
    assert_equal [ "one_off", nil, "once" ], [ stream.kind, stream.every_years, stream.frequency ]
    assert stream.update(frequency: "week", amount: "10")
    assert_equal [ "expense", 520 ], [ stream.kind, stream.annual_amount ]
  end

  private
    def line(key)
      RetirementPlan::Preset.find(key).apply(RetirementPlan::Stream.new, outlook: outlook)
    end

    def marketplace
      line("marketplace")
    end

    # As the plan is saved.
    def outlook
      @plan.save!
      RetirementPlan::Outlook.new(RetirementPlan.find(@plan.id), as_of: AS_OF)
    end
end
