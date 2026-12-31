# Two of the user's plans side by side.
class Planning::ComparisonsController < ApplicationController
  before_action :require_preview_features!
  before_action :enter_planning_mode, only: :show
  before_action :set_plans

  def show
    @breadcrumbs = [ [ t("breadcrumbs.planning"), planning_root_path ], [ t("breadcrumbs.compare"), nil ] ]
    @goal = params[:goal].presence_in(RetirementPlan::Optimizer::GOALS.keys)
    return if @second.nil?

    @comparison = RetirementPlan::Comparison.new(@first, @second, balance_sheet: Current.family.balance_sheet, as_of: Date.current)
  end

  private
    # The plans the URL names. Without them, a What If against its own plan,
    # or the main plan against the chosen one or the next.
    def set_plans
      @plans = Current.user.retirement_plans.in_order.includes(:baseline).to_a
      selected = RetirementPlan.selected_for(Current.user)

      @first = named(:first) || selected.baseline || @plans.find(&:main?)
      @second = named(:second) || (selected if selected.persisted? && selected != @first) || @plans.find { |plan| plan != @first }
    end

    def named(side)
      @plans.find { |plan| plan.id == params[side] } || raise(ActiveRecord::RecordNotFound) if params[side].present?
    end
end
