require "application_system_test_case"

# An investment account can't be added from a provider's setup page until it has
# a type. The browser blocks the form, and only for accounts being added as
# investments.
class InvestmentTypeRequiredTest < ApplicationSystemTestCase
  setup do
    sign_in users(:family_admin)
  end

  test "SimpleFIN setup suggests a type and holds the form until each investment has one" do
    item = families(:dylan_family).simplefin_items.create!(name: "SimpleFIN", access_url: "https://example.com/access")
    named, unnamed, skipped = [ "Vanguard 401(k)", "Individual", "Old account" ].map do |name|
      item.simplefin_accounts.create!(name: name, account_id: "sf_#{name.parameterize}", currency: "USD", current_balance: 100, account_type: "investment",
        raw_holdings_payload: name == "Old account" ? [] : [ { "symbol" => "VTI" } ])
    end
    SimplefinItem.any_instance.stubs(:sync_later)

    visit setup_accounts_simplefin_item_path(item)
    assert_field "account_subtypes[#{named.id}]", with: "401k"
    assert_no_field "account_subtypes[#{skipped.id}]"

    click_on "Create Accounts"
    assert_equal "true", page.evaluate_script("document.querySelector('select[name=\"account_subtypes[#{unnamed.id}]\"]').matches(':invalid')").to_s
    assert_current_path setup_accounts_simplefin_item_path(item)

    select "Brokerage", from: "account_subtypes[#{unnamed.id}]"
    click_on "Create Accounts"
    assert_current_path accounts_path

    assert_equal [ "401k", "brokerage", nil ], [ named, unnamed, skipped ].map { |account| account.reload.current_account&.subtype }
  end

  test "an unchecked account needs no type" do
    item = questrade_items(:one)
    account = questrade_accounts(:one)
    visit setup_accounts_questrade_item_path(item)
    assert_field "accounts[#{account.id}][subtype]", with: "tfsa"

    select I18n.t("questrade_items.setup_accounts.types.depository"), from: "accounts[#{account.id}][account_type]"
    assert_no_field "accounts[#{account.id}][subtype]"

    snaptrade_account = snaptrade_accounts(:fidelity_401k)
    snaptrade_account.update!(name: "Individual", account_type: nil)
    visit setup_accounts_snaptrade_item_path(snaptrade_account.snaptrade_item)
    field = "document.querySelector('select[name=\"account_subtypes[#{snaptrade_account.id}]\"]').required"
    assert_field "account_subtypes[#{snaptrade_account.id}]"
    assert page.evaluate_script(field)
    uncheck "account_#{snaptrade_account.id}"
    assert_not page.evaluate_script(field)
  end
end
