class Planning::SavingsAccountsController < ApplicationController
  include PlanningAccountSaves

  def update
    save_new_plan
    priorities = RetirementPlan::SavingsPriorities.new(@retirement_plan)
    if priorities.update(params[:savings_account_id], target_rows)
      redirect_back_or_to planning_accounts_path, status: :see_other
    else
      redirect_to planning_flows_path(plan_id: @retirement_plan.id), status: :see_other, alert: t(".invalid")
    end
  end

  private
    def target_rows
      return unless params.key?(:targets)

      rows = params.slice(:targets).permit(targets: [ :account_id, :amount ])[:targets]
      raise ActionController::BadRequest unless rows.is_a?(ActionController::Parameters)

      rows.keys.sort_by(&:to_i).map { |key| rows.fetch(key) }
    end
end
