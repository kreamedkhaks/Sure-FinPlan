class AddSourceAccountsToTaxStrategies < ActiveRecord::Migration[8.1]
  def change
    change_table :retirement_plans, bulk: true do |t|
      t.uuid :conversions_account_ids, array: true, null: false, default: []
      t.uuid :harvests_account_ids, array: true, null: false, default: []
    end
  end
end
