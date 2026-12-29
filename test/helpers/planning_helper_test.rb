require "test_helper"

class PlanningHelperTest < ActionView::TestCase
  include ApplicationHelper

  test "short_money keeps three figures" do
    {
      0 => "$0", 9_499 => "$9,499", 12_345 => "$12.3K", 394_700 => "$395K", 999_999 => "$1M",
      1_213_456 => "$1.21M", 7_520_000 => "$7.52M", 1_500_000_000 => "$1.5B", -370_843 => "-$371K"
    }.each do |amount, short|
      assert_equal short, short_money(Money.new(amount, "USD"))
    end
  end

  test "short_money puts the unit before a trailing symbol" do
    I18n.with_locale(:de) do
      assert_match(/\A1,21M\s?€\z/, short_money(Money.new(1_213_456, "EUR")))
    end
  end

  test "short_money_tag keeps the exact amount" do
    assert_includes short_money_tag(Money.new(1_213_456.78, "USD")), "$1,213,456.78"
  end
end
