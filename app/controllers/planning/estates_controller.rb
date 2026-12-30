# What comes off the plan's estate before the heirs have it.
class Planning::EstatesController < ApplicationController
  include PlanningAccountSaves

  def edit
  end

  def update
    save_new_plan

    if @retirement_plan.update(estate_params)
      respond_to do |format|
        format.html { redirect_back_or_to planning_assets_path, status: :see_other, notice: t(".success") }
        format.turbo_stream do
          flash[:notice] = t(".success")
          render turbo_stream: turbo_stream.action(:redirect, url_from(request.referer) || planning_assets_path)
        end
      end
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def estate_params
      params.require(:retirement_plan).permit(:estate_stepped_up_basis, *RetirementPlan::EstateTerms::RATES.map { |rate| :"#{rate}_percent" })
    end
end
