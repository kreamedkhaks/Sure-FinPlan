# A property in the plan: what it grows by, and what owning it costs. Found by
# its account.
class Planning::HomesController < ApplicationController
  include PlanningAccountSaves

  before_action :set_account

  def edit
    @home = RetirementPlan::Home.new(plan: @retirement_plan, account: @account, as_of: Date.current)
  end

  def update
    save_new_plan
    @home = RetirementPlan::Home.new(plan: @retirement_plan, account: @account, as_of: Date.current, **home_params.to_h.symbolize_keys)

    if @home.save
      saved t(".success", home: @account.name)
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def set_account
      @account = @retirement_plan.homes.find(params[:id])
    end

    # The form opens over the accounts or the plan's spending, and goes back to it.
    def saved(notice)
      respond_to do |format|
        format.html { redirect_back_or_to planning_accounts_path, status: :see_other, notice: notice }
        format.turbo_stream do
          flash[:notice] = notice
          render turbo_stream: turbo_stream.action(:redirect, url_from(request.referer) || planning_accounts_path)
        end
      end
    end

    def home_params
      params.require(:retirement_plan_home).permit(:growth_rate_percent, *RetirementPlan::Home::COSTS.flat_map { |cost| [ cost, "#{cost}_unit" ] }, replaced_ids: [])
    end
end
