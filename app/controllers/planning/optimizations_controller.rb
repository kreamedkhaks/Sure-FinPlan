# Tax strategies for the plan: the best found for a goal, and one of the user's
# own. Trying one opens it as a What If, beside the plan as it was.
class Planning::OptimizationsController < ApplicationController
  include PlanningSection

  before_action :set_goal

  # The search's own lazy frame, as it runs the plan many times over.
  def results
    raise ActiveRecord::RecordNotFound unless @retirement_plan.persisted?

    saved = @retirement_plan.with_saved_strategy
    @results = RetirementPlan::OptimizerCache.fetch(saved, goal: @goal, balance_sheet: balance_sheet, as_of: @as_of)
    return if @results.nil?

    @optimizer = RetirementPlan::Optimizer.new(saved, goal: @goal, balance_sheet: balance_sheet, as_of: @as_of)
    @trying = @optimizer.attempt(@retirement_plan.strategy_settings) if @retirement_plan.strategy_settings != saved.strategy_settings
  end

  def update
    raise ActiveRecord::RecordNotFound unless @retirement_plan.persisted?

    @retirement_plan.assign_attributes(strategy_params)
    if @retirement_plan.valid?
      draft = open_draft
      Current.user.select_retirement_plan(draft)
      redirect_to planning_comparison_path(first: draft.what_if_of_id, second: draft.id, goal: params[:goal] && @goal), status: :see_other, notice: t(".success")
    else
      render :show, status: :unprocessable_entity
    end
  end

  private
    def set_goal
      @goal = params[:goal].presence_in(RetirementPlan::Optimizer::GOALS.keys) || RetirementPlan::Optimizer::DEFAULT_GOAL
      @goal = RetirementPlan::Optimizer::DEFAULT_GOAL if @goal == "health" && !@retirement_plan.health_coverage?
    end

    def open_draft
      plan = @retirement_plan.reload
      draft = plan.what_if? ? plan : plan.start_what_if!
      draft.update!(strategy_params)
      draft
    end

    # An order is sent only with a strategy that has one.
    def strategy_params
      params.require(:retirement_plan).permit(*RetirementPlan::TaxStrategies::STRATEGY_ATTRIBUTES, withdrawal_order: []).tap do |settings|
        settings[:withdrawal_order] = settings[:withdrawal_order].compact_blank if settings.key?(:withdrawal_order)
      end
    end
end
