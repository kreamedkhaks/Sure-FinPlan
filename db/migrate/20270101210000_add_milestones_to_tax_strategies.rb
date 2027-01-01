class AddMilestonesToTaxStrategies < ActiveRecord::Migration[8.1]
  # A What If that is open already has its plan's milestones by name.
  COPIES = <<~SQL.squish
    UPDATE retirement_plan_milestones copies SET copied_from_id = originals.id
    FROM retirement_plans drafts, retirement_plan_milestones originals
    WHERE copies.retirement_plan_id = drafts.id AND originals.retirement_plan_id = drafts.what_if_of_id AND originals.name = copies.name
      AND (SELECT COUNT(*) FROM retirement_plan_milestones others
           WHERE others.retirement_plan_id IN (drafts.id, drafts.what_if_of_id) AND others.name = copies.name) = 2
  SQL

  # What the ends of a tax strategy's windows happen with in place of an age:
  # "retirement" or a milestone's id, by the name of the end. And which
  # milestone one of a copied plan was copied from, so that a strategy can be
  # carried from a plan to its What If.
  def change
    add_column :retirement_plans, :strategy_anchors, :jsonb, default: {}, null: false
    add_check_constraint :retirement_plans, "jsonb_typeof(strategy_anchors) = 'object'", name: "chk_retirement_plans_strategy_anchors"
    add_reference :retirement_plan_milestones, :copied_from, type: :uuid, foreign_key: { to_table: :retirement_plan_milestones, on_delete: :nullify }
    up_only { execute COPIES }
  end
end
