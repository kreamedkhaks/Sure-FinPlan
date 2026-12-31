class AddPresetToRetirementPlanStreams < ActiveRecord::Migration[8.1]
  # What the line is, such as travel. Null for one that goes by its type and name.
  def change
    add_column :retirement_plan_streams, :preset, :string
  end
end
