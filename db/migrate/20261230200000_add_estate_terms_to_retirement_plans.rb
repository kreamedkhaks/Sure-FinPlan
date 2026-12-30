class AddEstateTermsToRetirementPlans < ActiveRecord::Migration[8.1]
  # What comes off an estate before the heirs have it, as shares.
  def change
    change_table :retirement_plans, bulk: true do |t|
      t.decimal :estate_heirs_tax_rate, precision: 5, scale: 4, default: "0.25", null: false
      t.boolean :estate_stepped_up_basis, default: true, null: false
      t.decimal :estate_selling_rate, precision: 5, scale: 4, default: "0.06", null: false
      t.decimal :estate_admin_rate, precision: 5, scale: 4, default: "0.01", null: false
      t.decimal :estate_charity_rate, precision: 5, scale: 4, default: "0.0", null: false
      t.check_constraint "LEAST(estate_heirs_tax_rate, estate_selling_rate, estate_admin_rate, estate_charity_rate) >= 0 AND " \
                         "GREATEST(estate_heirs_tax_rate, estate_selling_rate, estate_admin_rate, estate_charity_rate) <= 1", name: "chk_retirement_plans_estate_rates"
    end
  end
end
