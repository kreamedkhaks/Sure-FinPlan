class CreateRetirementPlanPurchases < ActiveRecord::Migration[8.1]
  def change
    create_table :retirement_plan_purchases, id: :uuid do |t|
      t.references :retirement_plan, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false, limit: 80
      t.string :kind, null: false
      t.date :buy_on, null: false
      t.date :sell_on
      t.decimal :price, null: false, precision: 18, scale: 2
      %i[loan closing_cost annual_cost selling_cost].each do |field|
        t.decimal field, null: false, precision: 18, scale: 2, default: 0
      end
      t.integer :term, null: false, default: 30
      t.decimal :apr, null: false, precision: 7, scale: 4, default: 0
      t.decimal :growth, null: false, precision: 7, scale: 4, default: 3
      t.timestamps
      t.check_constraint "kind IN ('home', 'vehicle') AND length(trim(name)) > 0", name: "chk_plan_purchase_kind"
      t.check_constraint "price > 0 AND loan BETWEEN 0 AND price AND closing_cost >= 0 AND annual_cost >= 0 AND selling_cost >= 0", name: "chk_plan_purchase_amounts"
      t.check_constraint "term BETWEEN 1 AND 50 AND apr BETWEEN 0 AND 100 AND growth BETWEEN -100 AND 100", name: "chk_plan_purchase_rates"
      t.check_constraint "sell_on IS NULL OR sell_on > buy_on", name: "chk_plan_purchase_dates"
    end
  end
end
