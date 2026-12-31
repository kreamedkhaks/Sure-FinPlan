# The tax strategies most people consider, each ready to use as it is.
module RetirementPlan::CommonStrategies
  CONVERT = { "strategy_converts" => true }.freeze
  SHIELD = { "strategy_shields" => true }.freeze
  HARVEST = { "strategy_harvests" => true }.freeze
  # As long as each matters: no tax on investment income, no surcharge and a
  # subsidy kept.
  CEILINGS = { "strategy_avoids_niit" => true, "strategy_surcharge_tier" => 0, "strategy_subsidy_limit" => RetirementPlan::HealthCosts::MARKETPLACE[:limit] }.freeze
  # The tax bracket of gains that goes with each bracket of income.
  GAINS = { 12 => 0, 22 => 15, 24 => 15 }.freeze

  # By key, the settings each changes: see RetirementPlan::TaxStrategies.
  ALL = {
    **GAINS.keys.to_h { |rate| [ "convert_shield_#{rate}", { "strategy_bracket" => rate, **CONVERT, **SHIELD } ] },
    **GAINS.to_h { |rate, gains| [ "harvest_#{rate}", { "strategy_bracket" => rate, "strategy_gains_limit" => gains, **CONVERT, **SHIELD, **HARVEST } ] },
    **[ 0, 1 ].to_h { |tier| [ "cliff_#{tier + 1}", { "strategy_target" => "surcharge", "strategy_surcharge_tier" => tier, **CONVERT, **SHIELD } ] },
    **GAINS.to_h { |rate, gains| [ "ceilings_#{rate}", { "strategy_bracket" => rate, "strategy_gains_limit" => gains, **CONVERT, **SHIELD, **HARVEST, **CEILINGS } ] },
    "shield_10" => { "strategy_bracket" => 10, **SHIELD },
    "shield_35" => { "strategy_bracket" => 35, **SHIELD }
  }.freeze
end
