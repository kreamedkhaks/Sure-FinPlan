require "test_helper"

class RetirementPlan::AccountSuggestionTest < ActiveSupport::TestCase
  test "cash keeps up with prices, holds steady and is always free to use" do
    cash = suggest(Depository.new(subtype: "savings"))

    assert_equal :cash, cash.kind
    assert cash.steady?
    assert_equal "0.03".to_d, cash.growth_rate(inflation_rate: "0.03".to_d)
    assert_nil cash.access_age
    assert_equal 0, cash.penalty_rate
  end

  test "retirement accounts of the United States open at 59 and a half, with a tenth lost before" do
    %w[401k roth_ira].each do |subtype|
      account = suggest(Investment.new(subtype: subtype))

      assert_equal :retirement, account.kind
      assert_equal [ "59.5".to_d, "0.1".to_d ], [ account.access_age, account.penalty_rate ]
      assert_nil account.growth_rate(inflation_rate: "0.03".to_d)
      assert_not account.steady?
    end
  end

  test "a health savings account opens at 65, with a fifth lost before, wherever it is held" do
    [ Investment.new(subtype: "hsa"), Depository.new(subtype: "hsa") ].each do |accountable|
      account = suggest(accountable)

      assert_equal [ :retirement, 65, "0.2".to_d ], [ account.kind, account.access_age, account.penalty_rate ]
    end
  end

  test "other countries' retirement accounts are kept for last without United States rules" do
    account = suggest(Investment.new(subtype: "sipp"))

    assert_equal :retirement, account.kind
    assert_nil account.access_age
    assert_equal 0, account.penalty_rate
  end

  test "crypto and taxable investments are told apart" do
    assert_equal :crypto, suggest(Crypto.new(subtype: "wallet")).kind
    assert_equal :taxable, suggest(Investment.new(subtype: "brokerage")).kind
  end

  test "each account's money has a type to be drawn on by" do
    sources = %w[401k sipp hsa roth_ira isa brokerage].index_with { |subtype| suggest(Investment.new(subtype: subtype)).source }

    assert_equal({ "401k" => :pretax, "sipp" => :pretax, "hsa" => :health, "roth_ira" => :tax_free, "isa" => :tax_free, "brokerage" => :taxable }, sources)
    assert_equal :cash, suggest(Depository.new(subtype: "savings")).source
  end

  test "a 457(b) has no early penalty, and only a Roth has layers" do
    assert_equal "open", suggest(Investment.new(subtype: "457b")).access.kind
    assert_equal %w[roth_401k roth_ira], %w[401k 457b hsa ira roth_401k roth_ira isa brokerage].select { |subtype| suggest(Investment.new(subtype: subtype)).layered? }
  end

  test "another member's account is the partner's, and only a retirement account has one owner" do
    user = users(:family_admin)
    owner = ->(subtype, held_by) { RetirementPlan::AccountSuggestion.new(Account.new(accountable: Investment.new(subtype: subtype), owner: held_by)).owner(user: user) }

    assert_equal %i[you both], [ owner.call("ira", user), owner.call("brokerage", user) ]
    assert_equal %i[partner partner], [ owner.call("ira", users(:family_member)), owner.call("brokerage", users(:family_member)) ]
  end

  private
    def suggest(accountable)
      RetirementPlan::AccountSuggestion.new(Account.new(accountable: accountable, subtype: accountable.subtype))
    end
end
