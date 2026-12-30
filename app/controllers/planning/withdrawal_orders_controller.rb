# The order a plan draws on its types of money.
class Planning::WithdrawalOrdersController < ApplicationController
  include PlanningAccountSaves

  # Asked by the list itself, which has moved already.
  def update
    save_new_plan
    @retirement_plan.reorder_withdrawals(Array(params[:sources]).map(&:to_s))
    @retirement_plan.save!
    head :ok
  end

  def destroy
    @retirement_plan.update!(withdrawal_order: []) if @retirement_plan.persisted?
    redirect_back_or_to planning_root_path, status: :see_other
  end
end
