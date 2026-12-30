# What saving something about a plan's accounts has in common.
module PlanningAccountSaves
  extend ActiveSupport::Concern
  include RetirementPlanScoped

  included do
    before_action :require_preview_features!
    before_action :set_retirement_plan
  end

  private
    # The account is open on a page of the plan like any other, in the menu under
    # `step`. The plan is read again, so nothing entered here is in it.
    def set_account_page(step:, breadcrumb:)
      enter_planning_mode
      @planning_step = step
      @outlook = saved_outlook
      set_account_roles
      @breadcrumbs = [ [ t("breadcrumbs.planning"), planning_root_path ], [ breadcrumb, step ], [ @account.name, nil ] ]
    end

    def set_account_roles
      @account_roles = RetirementPlan::AccountRoles.new(@outlook.plan, balance_sheet: Current.family.balance_sheet, as_of: @outlook.as_of)
    end

    def saved_outlook
      plan = @retirement_plan.new_record? ? RetirementPlan.for(Current.user) : Current.user.retirement_plans.find(@retirement_plan.id)
      RetirementPlan::Outlook.new(plan, as_of: Date.current)
    end

    # An account's settings can be the first thing a user saves about their plan.
    def save_new_plan
      @retirement_plan = RetirementPlan.create_or_find_by!(user: Current.user, main: true) if @retirement_plan.new_record?
    end

    def set_account
      @account = @retirement_plan.eligible_funding_accounts.find(params[:id])
    end
end
