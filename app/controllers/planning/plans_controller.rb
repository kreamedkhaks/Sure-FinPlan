# The user's retirement plans: naming, copying and deleting them. A new plan
# here is a copy of one they have; Planning::SetupsController sets up others.
class Planning::PlansController < ApplicationController
  before_action :require_preview_features!
  before_action :enter_planning_mode, only: :index
  before_action :set_source, only: %i[new create]
  before_action :set_plan, only: %i[edit update destroy]

  def index
    @plans = plans.kept.in_order.includes(:what_if)
    @selected = RetirementPlan.selected_for(Current.user)
    @breadcrumbs = [ [ t("breadcrumbs.planning"), planning_root_path ], [ t("breadcrumbs.retirement_plans"), nil ] ]
  end

  def new
    @plan = RetirementPlan.new(user: Current.user, main: false)
  end

  # A What If saved under a name becomes the plan itself; any other plan is
  # copied.
  def create
    if @source.what_if?
      @plan = @source
      saved = @plan.save_what_if_as(plan_params[:name])
    else
      @plan = RetirementPlan.new(user: Current.user, main: false, **plan_params)
      saved = @plan.valid?
      @plan = @source.copy!(name: @plan.name) if saved
    end

    if saved
      Current.user.select_retirement_plan(@plan)
      redirect_from_modal planning_root_path, t(".success", name: @plan.name)
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if @plan.update(plan_params)
      redirect_from_modal planning_plans_path, t(".success")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    return redirect_to(planning_plans_path, status: :see_other, alert: t(".main_plan")) if @plan.main?

    @plan.destroy!
    redirect_to planning_plans_path, status: :see_other, notice: t(".success")
  end

  private
    def plans
      Current.user.retirement_plans
    end

    def set_source
      @source = plans.find(params[:from])
    end

    def set_plan
      @plan = plans.kept.find(params[:id])
    end

    def plan_params
      params.require(:retirement_plan).permit(:name)
    end

    # The forms sit in a modal, whose frame a plain redirect would stay in.
    def redirect_from_modal(path, notice)
      respond_to do |format|
        format.html { redirect_to path, status: :see_other, notice: notice }
        format.turbo_stream do
          flash[:notice] = notice
          render turbo_stream: turbo_stream.action(:redirect, path)
        end
      end
    end
end
