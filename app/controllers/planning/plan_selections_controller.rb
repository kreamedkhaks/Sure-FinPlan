# Which of the user's plans the planning pages show.
class Planning::PlanSelectionsController < ApplicationController
  before_action :require_preview_features!

  def update
    Current.user.select_retirement_plan(Current.user.retirement_plans.find(params[:plan_id]))
    redirect_back_or_to planning_root_path, status: :see_other
  end
end
