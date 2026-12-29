# Setting up a new plan, a step at a time: its income, spending and retirement.
class Planning::SetupsController < ApplicationController
  before_action :require_preview_features!
  before_action :enter_planning_mode, only: :show
  before_action :set_breadcrumbs, except: :preview

  def show
    @setup = RetirementPlan::Setup.start(user: Current.user, as_of: Date.current)
  end

  def create
    @setup = submitted_setup

    if @setup.save
      Current.user.select_retirement_plan(@setup.plan)
      redirect_to planning_root_path, status: :see_other, notice: t(".success")
    else
      enter_planning_mode
      render :show, status: :unprocessable_entity
    end
  end

  # The plan as the form has it so far, saved nowhere. Posted, so that what
  # someone earns is not in a URL.
  def preview
    @setup = submitted_setup
    @outlook = RetirementPlan::Outlook.new(@setup.plan, as_of: @setup.as_of) if @setup.valid?
  end

  private
    def submitted_setup
      RetirementPlan::Setup.new(user: Current.user, as_of: Date.current, **setup_params).tap do |setup|
        setup.birth_year = setup.base.birth_year unless setup.asks_birth_year?
      end
    end

    def setup_params
      params.require(:setup).permit(
        :name, :birth_year, :retirement_age, :end_age, :monthly_spending, :no_income,
        incomes_attributes: [ RetirementPlan::Setup::Income.attribute_names ]
      ).to_h.symbolize_keys
    end

    def set_breadcrumbs
      @breadcrumbs = [ [ t("breadcrumbs.planning"), planning_root_path ], [ t("breadcrumbs.retirement_plans"), planning_plans_path ],
                       [ t("planning.setups.show.title"), nil ] ]
    end
end
