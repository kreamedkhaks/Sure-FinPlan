class AddDividendRateToRetirementPlanAccountSettings < ActiveRecord::Migration[8.1]
  # The part of an account's growth that is paid out and taxed each year. Null is
  # the usual rate of its kind.
  def change
    add_column :retirement_plan_account_settings, :dividend_rate, :decimal, precision: 5, scale: 4
    add_check_constraint :retirement_plan_account_settings, "dividend_rate IS NULL OR (dividend_rate >= 0 AND dividend_rate <= 0.2)",
                         name: "chk_retirement_plan_account_settings_dividend_rate"
  end
end
