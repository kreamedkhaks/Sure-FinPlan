# What comes off the plan's estate before the heirs have it.
class Planning::EstatesController < ApplicationController
  include PlanningAccountSaves

  def edit
    set_page
  end

  # What the estate keeps with the changes in the panel, saved nowhere.
  def preview
    saved = saved_outlook
    @saved = estate_of(saved)
    @retirement_plan.assign_attributes(estate_params)

    if @retirement_plan.valid?
      @estate = estate_of(RetirementPlan::Outlook.new(@retirement_plan, as_of: saved.as_of))
      @errors = []
    else
      @errors = @retirement_plan.errors.full_messages
      @estate, @saved = @saved, nil
    end
  end

  def update
    save_new_plan

    if @retirement_plan.update(estate_params)
      redirect_to planning_assets_path, status: :see_other, notice: t(".success")
    else
      set_page
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def set_page
      enter_planning_mode
      @planning_step = planning_assets_path
      @outlook = saved_outlook
      @estate = estate_of(@outlook)
      @breadcrumbs = [ [ t("breadcrumbs.planning"), planning_root_path ], [ t("breadcrumbs.planning_assets"), planning_assets_path ], [ t("retirement_plans.estate.title"), nil ] ]
    end

    def estate_of(outlook)
      outlook.estate(balance_sheet: Current.family.balance_sheet)
    end

    def estate_params
      params.require(:retirement_plan).permit(:estate_stepped_up_basis, *RetirementPlan::EstateTerms::RATES.map { |rate| :"#{rate}_percent" })
    end
end
