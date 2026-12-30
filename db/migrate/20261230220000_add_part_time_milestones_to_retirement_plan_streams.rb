class AddPartTimeMilestonesToRetirementPlanStreams < ActiveRecord::Migration[8.1]
  # What part-time years start and end with, in place of a year.
  def change
    %i[part_time_from part_time_to].each do |side|
      add_reference :retirement_plan_streams, :"#{side}_milestone", type: :uuid, foreign_key: { to_table: :retirement_plan_milestones }
      add_column :retirement_plan_streams, :"#{side}_at_retirement", :boolean, default: false, null: false
    end
  end
end
