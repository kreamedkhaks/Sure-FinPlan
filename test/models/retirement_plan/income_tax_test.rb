require "test_helper"

class RetirementPlan::IncomeTaxTest < ActiveSupport::TestCase
  test "adds federal and payroll tax" do
    # 47,900 taxable: 1,240 in the first bracket and 4,260 in the second, then
    # 7.65% of the 64,000.
    assert_equal ((1_240 + 4_260 + 4_896) / 640.0).round(1), percent(64_000)
  end

  test "adds the state's tax where there is one" do
    assert_equal percent(64_000), percent(64_000, state: "TX")
    # 3.07% of all of it.
    assert_in_delta percent(64_000) + 3.1, percent(64_000, state: "PA"), 0.1
    assert_operator percent(64_000, state: "CA"), :>, percent(64_000)
  end

  test "taxes pay put into a workplace plan only for payroll" do
    # 41,500 taxable, over the 57,600 left.
    assert_equal ((1_240 + 3_492 + 4_896) / 576.0).round(1), percent(64_000, untaxed: 6_400)
    assert_equal 0, percent(1_000, untaxed: 1_000)
  end

  test "stops the Social Security part at its limit and takes less from a couple" do
    assert_operator percent(120_000, joint: true), :<, percent(120_000)
    assert_in_delta 37.7, percent(5_000_000), 0.2
  end

  test "adds up two people, together or apart" do
    pays = [ [ 100_000, 0 ], [ 100_000, 0 ] ]
    assert_equal percent(100_000), RetirementPlan::IncomeTax.new(pays).percent
    # The brackets of a couple are twice as wide here.
    assert_equal percent(100_000), RetirementPlan::IncomeTax.new(pays, joint: true).percent

    uneven = [ [ 180_000, 0 ], [ 20_000, 0 ] ]
    assert_operator RetirementPlan::IncomeTax.new(uneven, joint: true).percent, :<, RetirementPlan::IncomeTax.new(uneven).percent
  end

  test "owes nothing on no pay" do
    assert_equal 0, percent(0, state: "NY")
  end

  test "every state has brackets that rise for single people and couples, or no tax" do
    assert_equal 51, RetirementPlan::IncomeTax.states.size

    RetirementPlan::IncomeTax::TABLES[:states].each do |code, state|
      assert state[:name].present?
      assert_equal state.key?(:single), state.key?(:joint), code
      next unless state.key?(:single)

      %i[single joint].each do |filing|
        starts = state[filing][:brackets].map(&:last)
        assert_equal starts.sort.uniq, starts, "#{code} #{filing}"
        assert_equal state[filing][:brackets].map(&:first).sort, state[filing][:brackets].map(&:first), "#{code} #{filing}"
      end
    end
  end

  private
    def percent(pay, untaxed: 0, **options)
      RetirementPlan::IncomeTax.new([ [ pay, untaxed ] ], **options).percent
    end
end
