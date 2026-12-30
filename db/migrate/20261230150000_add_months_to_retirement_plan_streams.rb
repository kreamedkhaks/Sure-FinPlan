class AddMonthsToRetirementPlanStreams < ActiveRecord::Migration[8.1]
  TABLE = :retirement_plan_streams

  # From 1 for January. Null is January where a line starts, or goes part-time,
  # and December where that ends.
  def change
    %i[start_month end_month part_time_from_month part_time_to_month].each do |column|
      add_column TABLE, column, :integer
      add_check_constraint TABLE, "#{column} IS NULL OR #{column} BETWEEN 1 AND 12", name: "chk_#{TABLE}_#{column}"
    end
  end
end
