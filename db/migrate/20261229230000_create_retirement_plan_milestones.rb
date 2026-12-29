class CreateRetirementPlanMilestones < ActiveRecord::Migration[8.1]
  # Moments in a plan the user names, what makes each one happen, and the
  # streams that start or end with one, or with retirement. A link to a
  # milestone has no `on_delete`: dropping it would start or end the stream at
  # another time, so the app settles that first.
  def change
    create_table :retirement_plan_milestones, id: :uuid do |t|
      t.references :retirement_plan, null: false, type: :uuid, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.string :preset, null: false, default: "custom"
      t.string :icon
      t.text :notes
      t.boolean :active, null: false, default: true
      t.boolean :show_on_chart, null: false, default: true
      t.boolean :warn_if_never, null: false, default: true
      t.timestamps
    end

    create_table :retirement_plan_milestone_criteria, id: :uuid do |t|
      t.references :milestone, null: false, type: :uuid, foreign_key: { to_table: :retirement_plan_milestones, on_delete: :cascade }
      t.integer :position, null: false, default: 0
      t.string :joiner, null: false, default: "and"
      t.string :subject, null: false
      t.string :operator, null: false
      t.integer :year
      t.integer :age
      t.references :other_milestone, type: :uuid, foreign_key: { to_table: :retirement_plan_milestones }
      t.boolean :at_retirement, null: false, default: false
      t.integer :offset_years, null: false, default: 0
      t.string :metric
      t.string :target
      t.decimal :amount, precision: 19, scale: 4
      t.timestamps

      t.check_constraint "joiner IN ('and', 'or')", name: "chk_retirement_plan_milestone_criteria_joiner"
      t.check_constraint "subject IN ('year', 'age', 'milestone', 'metric')", name: "chk_retirement_plan_milestone_criteria_subject"
    end

    change_table :retirement_plan_streams, bulk: true do |t|
      %w[start end].each do |side|
        t.references :"#{side}_milestone", type: :uuid, foreign_key: { to_table: :retirement_plan_milestones }
        t.boolean :"#{side}_at_retirement", null: false, default: false
        t.string :"#{side}_edge", null: false, default: side == "start" ? "from" : "until"
        t.integer :"#{side}_offset_years", null: false, default: 0
      end
    end
  end
end
