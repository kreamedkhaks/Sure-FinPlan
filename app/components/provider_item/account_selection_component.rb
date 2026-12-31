# frozen_string_literal: true

# The dialog for picking which of a connection's accounts to link: several to
# new accounts (select_accounts), or one to an existing account
# (select_existing_account, when `account:` is given). The provider turns its
# API payloads into Options; messages come from its own
# `<key>_items.select_accounts.*` / `select_existing_account.*` keys. A
# provider with more to ask for each new account passes `extra_fields:`, a
# lambda that renders them for one Option.
class ProviderItem::AccountSelectionComponent < ApplicationComponent
  Option = Data.define(:id, :name, :metadata) do
    def blank_name? = name.blank?
  end

  attr_reader :item, :options, :accountable_type, :account, :return_to, :extra_fields

  def initialize(item:, options:, return_to:, accountable_type: nil, account: nil, extra_fields: nil)
    @item = item
    @options = options
    @return_to = return_to
    @accountable_type = accountable_type
    @account = account
    @extra_fields = extra_fields
  end

  def provider_key
    item.provider_key
  end

  def existing_account?
    account.present?
  end

  def extra_fields_for?(option)
    extra_fields.present? && !existing_account? && !option.blank_name?
  end

  # A new investment account is asked for its type here, as it is created
  # straight from this form.
  def investment_type_for?(option)
    accountable_type == "Investment" && !existing_account? && !option.blank_name?
  end

  def subtype_data(option)
    { controller: "account-type-selector", account_type_selector_account_id_value: option.id, account_type_selector_type_value: accountable_type }
  end

  def account_checkbox_data
    return {} unless accountable_type == "Investment"

    { account_type_selector_target: "account", action: "account-type-selector#updateSubtype" }
  end

  def selectable?
    options.any? { |option| !option.blank_name? }
  end

  def form_url
    helpers.public_send(existing_account? ? :"link_existing_account_#{provider_key}_items_path" : :"link_accounts_#{provider_key}_items_path")
  end

  def cancel_path
    return_to || (existing_account? ? helpers.accounts_path : helpers.new_account_path)
  end

  def cancel_data
    { turbo_frame: "_top" }
  end

  def submit_disabled?
    !selectable?
  end

  def blank_name_border_classes
    "border-destructive bg-destructive/10"
  end

  def blank_name_text_class
    "text-destructive"
  end

  def selection_t(key, **options)
    t("#{provider_key}_items.#{existing_account? ? "select_existing_account" : "select_accounts"}.#{key}", **options)
  end
end
