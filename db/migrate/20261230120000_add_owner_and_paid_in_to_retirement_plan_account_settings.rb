class AddOwnerAndPaidInToRetirementPlanAccountSettings < ActiveRecord::Migration[8.1]
  TABLE = :retirement_plan_account_settings
  ACCESS = "chk_retirement_plan_account_settings_access"

  # "usual" goes by the kind of account, and is what an account without a
  # setting gets. "open" was the default until now, so a row that has it may
  # only have been saved for its growth or fee.
  def up
    change_column_default TABLE, :access, from: "open", to: "usual"
    remove_check_constraint TABLE, name: ACCESS
    add_check_constraint TABLE, "access IN ('usual', 'open', 'penalty', 'locked', 'never')", name: ACCESS
    execute "UPDATE #{TABLE} SET access = 'usual' WHERE access = 'open'"

    # Null goes by who has the account in Sure.
    add_column TABLE, :owner, :string
    add_check_constraint TABLE, "owner IS NULL OR owner IN ('you', 'partner', 'both')", name: "chk_retirement_plan_account_settings_owner"
    # In the account's currency. Null is not known.
    add_column TABLE, :paid_in, :decimal, precision: 19, scale: 4
    add_check_constraint TABLE, "paid_in IS NULL OR paid_in >= 0", name: "chk_retirement_plan_account_settings_paid_in"
  end

  def down
    remove_column TABLE, :paid_in
    remove_column TABLE, :owner
    execute "UPDATE #{TABLE} SET access = 'open' WHERE access = 'usual'"
    remove_check_constraint TABLE, name: ACCESS
    add_check_constraint TABLE, "access IN ('open', 'penalty', 'locked', 'never')", name: ACCESS
    change_column_default TABLE, :access, from: "usual", to: "open"
  end
end
