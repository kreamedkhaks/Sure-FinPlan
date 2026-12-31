# A property in the plan: what it grows by, and what owning it costs. Found by
# its account.
class Planning::HomesController < ApplicationController
  include PlanningAccountSaves

  before_action :set_account

  def edit
    @home = home
    set_page
  end

  # The assets' chart with the changes in the panel, saved nowhere.
  def preview
    @home = home(**entered)
    @saved = saved_outlook

    if @home.valid?
      @home.apply
      @outlook = RetirementPlan::Outlook.new(@retirement_plan, as_of: @saved.as_of)
      @changed = @account
      @errors = []
    else
      @errors = @home.errors.full_messages
      @outlook, @saved = @saved, nil
    end
    set_account_roles(changed: @changed)
  end

  def update
    save_new_plan
    @home = home(**entered)

    if @home.save
      redirect_to planning_assets_path, status: :see_other, notice: t(".success", home: @account.name)
    else
      set_page
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def set_account
      @account = @retirement_plan.homes.find(params[:id])
    end

    def home(**answers)
      RetirementPlan::Home.new(plan: @retirement_plan, account: @account, as_of: Date.current, **answers)
    end

    def set_page
      set_account_page(step: planning_assets_path, breadcrumb: t("breadcrumbs.planning_assets"))
    end

    def entered
      home_params.to_h.symbolize_keys
    end

    def home_params
      params.require(:retirement_plan_home).permit(:value, :growth_rate_percent, *RetirementPlan::Home::COSTS.flat_map { |cost| [ cost, "#{cost}_unit" ] }, replaced_ids: [])
    end
end
