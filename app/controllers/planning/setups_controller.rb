# Setting up a new plan, a screen at a time, with the plan so far beside the
# questions about money. Everything not answered is estimated.
class Planning::SetupsController < ApplicationController
  layout "full_window"

  before_action :require_preview_features!
  before_action :enter_planning_mode, only: %i[show ready]
  before_action :set_plan, only: %i[ready update]

  def show
    @setup = RetirementPlan::Setup.start(user: Current.user, as_of: Date.current)
  end

  def create
    @setup = submitted_setup

    if @setup.save
      Current.user.select_retirement_plan(@setup.plan)
      redirect_to ready_planning_setup_path(plan_id: @setup.plan.id), status: :see_other
    else
      enter_planning_mode
      render :show, status: :unprocessable_entity
    end
  end

  # The plan as the form has it so far, saved nowhere. Posted, so that what
  # someone earns is not in a URL.
  def preview
    @setup = submitted_setup
    @setup.before_spending = params[:before_spending] == "1"
    @valid = @setup.valid?
  end

  # What the setup made, and the plan's name.
  def ready
    set_outlook
  end

  def update
    if @plan.update(params.require(:retirement_plan).permit(:name))
      redirect_to planning_root_path, status: :see_other, notice: t(".success")
    else
      enter_planning_mode
      set_outlook
      render :ready, status: :unprocessable_entity
    end
  end

  private
    def submitted_setup
      RetirementPlan::Setup.new(user: Current.user, as_of: Date.current, **setup_params)
    end

    def setup_params
      person = RetirementPlan::Setup::Person.attribute_names
      permitted = params.require(:setup).permit(*RetirementPlan::Setup.attribute_names, you: person, partner: person, children: %i[name birth_year birth_month], accounts: {}, expenses: {})
      accounts = permitted.delete(:accounts)
      permitted.to_h.deep_symbolize_keys.merge(accounts: accounts&.to_h)
    end

    def set_plan
      @plan = Current.user.retirement_plans.kept.find(params[:plan_id])
    end

    def set_outlook
      @simulation = RetirementPlan::Outlook.new(@plan, as_of: Date.current).simulation
    end
end
