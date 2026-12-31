class CreateRetirementPlanContributions < ActiveRecord::Migration[8.1]
  RATES = %i[contribution_rate match_rate match_up_to].freeze
  RATES_CHECK = "contribution_rate >= 0 AND contribution_rate <= 1 AND match_up_to >= 0 AND match_up_to <= 1 AND match_rate >= 0".freeze

  # What goes from an income into retirement accounts, one row an account, in
  # place of the one contribution and match an income had.
  def up
    create_table :retirement_plan_contributions, id: :uuid do |t|
      t.references :stream, type: :uuid, null: false, foreign_key: { to_table: :retirement_plan_streams, on_delete: :cascade }
      t.references :account, type: :uuid, foreign_key: { on_delete: :nullify }
      t.string :funding, null: false, default: "always"
      t.decimal :own_rate, precision: 5, scale: 4, null: false, default: 0
      t.decimal :employer_rate, precision: 5, scale: 4, null: false, default: 0
      t.string :limit_kind, null: false, default: "us"
      t.decimal :yearly_limit, precision: 19, scale: 4
      t.boolean :roth_employer, null: false, default: false
      t.boolean :roth_catch_up, null: false, default: false
      t.integer :position, null: false, default: 0
      t.timestamps

      t.check_constraint "own_rate >= 0 AND own_rate <= 1 AND employer_rate >= 0 AND employer_rate <= 1", name: "chk_retirement_plan_contributions_rates"
      t.check_constraint "funding IN ('always', 'income')", name: "chk_retirement_plan_contributions_funding"
      t.check_constraint "limit_kind IN ('us', 'custom', 'none') AND (limit_kind <> 'custom' OR yearly_limit > 0)", name: "chk_retirement_plan_contributions_limit"
    end

    # As they were counted until now: out of what the year saves, without a limit.
    execute <<~SQL
      INSERT INTO retirement_plan_contributions (stream_id, funding, limit_kind, own_rate, employer_rate, created_at, updated_at)
      SELECT id, 'income', 'none', contribution_rate, LEAST(match_rate * LEAST(contribution_rate, match_up_to), 1), now(), now()
      FROM retirement_plan_streams WHERE contribution_rate > 0
    SQL

    remove_check_constraint :retirement_plan_streams, name: "chk_retirement_plan_streams_contributions"
    change_table(:retirement_plan_streams, bulk: true) { |t| t.remove(*RATES) }
  end

  # A stream has room for one again, so several come back as their sum.
  def down
    change_table :retirement_plan_streams, bulk: true do |t|
      RATES.each { |rate| t.decimal rate, precision: 5, scale: 4, null: false, default: 0 }
    end
    add_check_constraint :retirement_plan_streams, RATES_CHECK, name: "chk_retirement_plan_streams_contributions"

    execute <<~SQL
      UPDATE retirement_plan_streams SET
        contribution_rate = LEAST(own, 1),
        match_rate = CASE WHEN employer <= own THEN 1 ELSE LEAST(employer / own, 9.9999) END,
        match_up_to = LEAST(employer, own, 1)
      FROM (SELECT stream_id, SUM(own_rate) AS own, SUM(employer_rate) AS employer FROM retirement_plan_contributions GROUP BY stream_id) AS sums
      WHERE sums.stream_id = retirement_plan_streams.id AND own > 0
    SQL

    drop_table :retirement_plan_contributions
  end
end
