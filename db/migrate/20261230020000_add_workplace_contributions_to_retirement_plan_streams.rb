class AddWorkplaceContributionsToRetirementPlanStreams < ActiveRecord::Migration[8.1]
  RATES = %i[contribution_rate match_rate match_up_to].freeze

  # What goes from pay into a workplace retirement plan before tax, and what
  # the employer adds: `match_rate` of it, on the first `match_up_to` of pay.
  def change
    change_table :retirement_plan_streams, bulk: true do |t|
      RATES.each { |rate| t.decimal rate, precision: 5, scale: 4, null: false, default: 0 }
    end

    add_check_constraint :retirement_plan_streams, "contribution_rate >= 0 AND contribution_rate <= 1 AND match_up_to >= 0 AND match_up_to <= 1 AND match_rate >= 0",
                         name: "chk_retirement_plan_streams_contributions"
  end
end
