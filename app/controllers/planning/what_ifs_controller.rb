# A What If: a draft of a plan to try changes on. `plan_id` is always the
# plan the draft is of, never the draft. Saving it as a new plan is
# Planning::PlansController#create.
class Planning::WhatIfsController < ApplicationController
  before_action :require_preview_features!
  before_action :set_plan

  def create
    Current.user.select_retirement_plan(@plan.start_what_if!)
    redirect_to planning_root_path, status: :see_other
  end

  # Keeps the draft's changes in the plan.
  def update
    what_if.keep_what_if!
    finish t(".success")
  end

  # Discards the draft.
  def destroy
    what_if.destroy!
    finish t(".success")
  end

  private
    def set_plan
      @plan = Current.user.retirement_plans.kept.find(params[:plan_id])
    end

    def what_if
      @plan.what_if || raise(ActiveRecord::RecordNotFound)
    end

    def finish(notice)
      Current.user.select_retirement_plan(@plan)
      redirect_to planning_root_path, status: :see_other, notice: notice
    end
end
