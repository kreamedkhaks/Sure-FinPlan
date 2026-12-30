# The user's accounts as the plan sees them, and the switch that decides
# which ones fund it. Always the signed-in user's own plan.
class Planning::AccountsController < ApplicationController
  include RetirementPlanScoped

  before_action :require_preview_features!
  before_action :enter_planning_mode, only: :index
  before_action :set_retirement_plan

  def index
    @as_of = Date.current
    @account_roles = RetirementPlan::AccountRoles.new(@retirement_plan, balance_sheet: Current.family.balance_sheet, as_of: @as_of)
    @account_settings = @retirement_plan.account_settings.includes(account: :accountable).index_by(&:account_id)
    @account_projection = RetirementPlan::Outlook.new(@retirement_plan, as_of: @as_of).account_projection
    @breadcrumbs = [ [ t("breadcrumbs.planning"), planning_root_path ], [ t("breadcrumbs.accounts"), nil ] ]
  end

  def update
    account = @retirement_plan.eligible_funding_accounts.find(params[:id])
    # Switching an account can be the first thing a user saves about their plan.
    @retirement_plan = RetirementPlan.create_or_find_by!(user: Current.user, main: true) if @retirement_plan.new_record?

    if @retirement_plan.update_funding(account, funds: ActiveModel::Type::Boolean.new.cast(params[:funds]))
      redirect_to planning_accounts_path, status: :see_other
    else
      redirect_to planning_accounts_path, status: :see_other, alert: t(".last_account")
    end
  end
end
