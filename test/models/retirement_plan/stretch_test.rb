require "test_helper"

class RetirementPlan::StretchTest < ActiveSupport::TestCase
  Stretch = RetirementPlan::Stretch
  Part = Stretch::Part

  test "a year's months come to what they do one at a time" do
    stretch = Stretch.new(withdrawal: 24_000)
    by_hand = 12.times.reduce(100_000.0) { |held, _| (held - 2_000) * 1.07**(1 / 12.0) }
    assert_in_delta by_hand, stretch.through(100_000.to_d, 1.07.to_d).closing, 0.0001

    saving = Stretch.new(share: 0.5, savings: 9_000, workplace: 3_000)
    by_hand = 6.times.reduce(100_000.0) { |held, _| held * 1.07**(1 / 12.0) + 2_000 }
    assert_in_delta by_hand, saving.through(100_000.to_d, Stretch.part_of(1.07.to_d, 0.5.to_d)).closing, 0.0001
  end

  test "money that runs out partway through the year pays for the months it can" do
    passed = Stretch.new(withdrawal: 12_000).through(5_500.to_d, 1.to_d)

    assert_equal [ 0, 6_500 ], [ passed.closing, passed.short ]
    assert_equal [ 0, 0 ], Stretch.new(withdrawal: 12_000).through(12_000.to_d, 1.to_d).then { |met| [ met.closing, met.short ] }
  end

  test "growth lets a year pay for more than it opened with" do
    assert_equal 0, Stretch.new(withdrawal: 12_000).through(11_900.to_d, 1.07.to_d).short
    assert_operator Stretch.new(withdrawal: 12_000).through(11_000.to_d, 1.07.to_d).short, :>, 0
  end

  test "a few days are a month of their own" do
    assert_equal [ 1, 6, 12 ], [ 1 / 372.0, 0.4973, 1 ].map { |share| Stretch.new(share: share).months }
  end

  test "what a year saves before it retires pays for its months after, and only the rest moves" do
    working, retired = Stretch.year([ Part.new(share: 0.5.to_d, net: 30_000.to_d), Part.new(share: 0.5.to_d, net: -20_000.to_d) ])
    assert_equal [ 10_000, 20_000 ], [ working.savings, working.held ]
    assert_equal [ 0, 0 ], [ retired.withdrawal, retired.held ]

    working, retired = Stretch.year([ Part.new(share: 0.5.to_d, net: 5_000.to_d), Part.new(share: 0.5.to_d, net: -20_000.to_d) ])
    assert_equal [ 0, 5_000 ], [ working.savings, working.held ]
    assert_equal 15_000, retired.withdrawal
  end

  test "a year's tax is paid evenly over it, all of it" do
    stretches = Stretch.year([ Part.new(share: 0.25.to_d, net: 9_000.to_d), Part.new(share: 0.75.to_d, net: -9_000.to_d) ], bill: 4_000.to_d)

    assert_equal [ 0, 4_000 ], [ stretches.sum(&:contribution), stretches.sum(&:withdrawn) ]
  end

  test "a one-off cost comes out at once, and one-off income pays for the year before the rest goes in" do
    year = ->(one_offs) { Stretch.year([ Part.new(share: 1.to_d, net: -12_000.to_d, one_offs: one_offs.to_d) ]).sole }

    assert_equal [ 5_000, 12_000, 0 ], year.(-5_000).then { |stretch| [ stretch.one_off, stretch.withdrawal, stretch.received ] }
    assert_equal [ 0, 7_000, 0 ], year.(5_000).then { |stretch| [ stretch.one_off, stretch.withdrawal, stretch.received ] }
    assert_equal [ 0, 0, 8_000 ], year.(20_000).then { |stretch| [ stretch.one_off, stretch.withdrawal, stretch.received ] }
  end

  test "its months one by one come to the same as all of them together" do
    first, last = Stretch.year([ Part.new(share: 0.5.to_d, net: 9_000.to_d, one_offs: 2_000.to_d), Part.new(share: 0.5.to_d, net: -10_800.to_d, month: 7, one_offs: -500.to_d) ])
    months = first.by_month + last.by_month

    assert_equal (1..12).to_a, months.map(&:month)
    assert_equal 1, months.sum(&:share).round(20)
    %i[withdrawal savings one_off received].each { |amount| assert_equal [ first, last ].sum(&amount), months.sum(&amount).round(10), amount }
    assert_equal [ first.held, last.held ], months.values_at(5, 11).map { |month| month.held.round(10) }

    together = [ first, last ].reduce(50_000.to_d) { |held, stretch| stretch.through(held, 1.05.to_d.power(stretch.share, 25)).closing }
    apart = months.reduce(50_000.to_d) { |held, month| month.through(held, 1.05.to_d.power(month.share, 25)).closing }
    assert_in_delta together, apart, 1e-9
  end

  test "a one-off moves as its own part of the year starts, and pays only for what comes after" do
    year = ->(one_offs) {
      Stretch.year([ Part.new(share: 0.5.to_d, net: -6_000.to_d), Part.new(share: 0.5.to_d, net: -6_000.to_d, month: 7, one_offs: one_offs.to_d) ])
        .map { |stretch| [ stretch.withdrawal, stretch.one_off, stretch.received, stretch.held ] }
    }

    assert_equal [ [ 6_000, 0, 0, 0 ], [ 6_000, 5_000, 0, 0 ] ], year.(-5_000)
    assert_equal [ [ 6_000, 0, 0, 0 ], [ 0, 0, 4_000, 0 ] ], year.(10_000)
  end

  test "a workplace plan gets its part, or all a year saves when that is less" do
    saved = ->(workplace) { Stretch.year([ Part.new(share: 1.to_d, net: 10_000.to_d, workplace: workplace.to_d) ]).sole.then { |stretch| [ stretch.savings, stretch.workplace ] } }

    assert_equal [ 7_000, 3_000 ], saved.(3_000)
    assert_equal [ 0, 10_000 ], saved.(15_000)
  end

  test "a year in two parts puts into a workplace plan what one in a single part does" do
    parts = [ [ 1, 0.25 ], [ 4, 0.75 ] ].map { |month, share| Part.new(share: share.to_d, net: 12_000 * share.to_d, workplace: 4_000 * share.to_d, month: month) }
    first, second = Stretch.year(parts)

    assert_equal [ 1_000, 3_000 ], [ first.workplace, second.workplace ]
    assert_equal [ 2_000, 6_000 ], [ first.savings, second.savings ]
    assert_equal [ 1, 4 ], [ first.month, second.month ]
  end
end
