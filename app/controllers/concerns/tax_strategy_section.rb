# A page of Planning about the plan's tax strategy, or a part of it. Every change
# opens as a What If, beside the plan as it was.
module TaxStrategySection
  extend ActiveSupport::Concern

  include PlanningSection

  # What a page's two charts start with.
  IMPACTS = %w[taxes net_legacy].freeze

  private
    def require_plan
      raise ActiveRecord::RecordNotFound unless @retirement_plan.persisted?
    end

    def shown_strategy?
      @outlook&.simulation && @retirement_plan.bracket_taxes? && @retirement_plan.tax_strategy_set_up?
    end

    # The plan's years, and what it is compared with.
    def set_paths(other)
      @with = strategy_path_for(@outlook)
      @without = strategy_path_for(RetirementPlan::Outlook.new(other, as_of: @as_of))
    end

    def strategy_path_for(outlook)
      RetirementPlan::StrategyPath.of(simulation: outlook.simulation, net_worth: outlook.net_worth(balance_sheet: balance_sheet), terms: outlook.plan.estate_terms)
    end

    def set_impact
      @place = params[:place] == "1" ? 1 : 0
      @metric = RetirementPlan::StrategyPath::METRICS.keys.find { |metric| metric == params[:metric] }
    end

    def open_draft(attributes)
      plan = @retirement_plan.reload
      draft = plan.what_if? ? plan : plan.start_what_if!
      draft.update!(plan.what_if? ? attributes : draft.strategy_from_baseline(attributes))
      Current.user.select_retirement_plan(draft)
    end
end
