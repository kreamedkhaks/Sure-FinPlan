class AddMilestonesToRetirementPlanPurchases < ActiveRecord::Migration[8.1]
  # What a purchase, its sale and its last replacement happen with, in place of
  # a date.
  def change
    %i[buy sell repeat_until].each do |side|
      add_reference :retirement_plan_purchases, :"#{side}_milestone", type: :uuid, foreign_key: { to_table: :retirement_plan_milestones }
      add_column :retirement_plan_purchases, :"#{side}_at_retirement", :boolean, default: false, null: false
    end
    change_column_null :retirement_plan_purchases, :buy_on, true
    add_check_constraint :retirement_plan_purchases, "buy_on IS NOT NULL OR buy_milestone_id IS NOT NULL OR buy_at_retirement", name: "chk_plan_purchase_bought"
  end
end
