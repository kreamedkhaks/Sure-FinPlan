# Which of the plan's accounts takes what a year saves.
class Planning::SavingsAccountsController < ApplicationController
  include PlanningAccountSaves

  def update
    account = @retirement_plan.eligible_funding_accounts.find(params[:savings_account_id]) if params[:savings_account_id].present?
    save_new_plan
    @retirement_plan.update!(savings_account: account)
    redirect_back_or_to planning_accounts_path, status: :see_other
  end
end
