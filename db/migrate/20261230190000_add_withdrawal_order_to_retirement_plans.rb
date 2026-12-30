class AddWithdrawalOrderToRetirementPlans < ActiveRecord::Migration[8.1]
  # The types of money a plan spends, first to last. Empty is the usual order.
  def change
    add_column :retirement_plans, :withdrawal_order, :string, array: true, default: [], null: false
  end
end
