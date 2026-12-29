class Planning::OverviewsController < ApplicationController
  before_action :require_preview_features!
  before_action :enter_planning_mode

  def show
    @as_of = Date.current
    @balance_sheet = Current.family.balance_sheet
    @retirement_plan = RetirementPlan.for(Current.user)
    @account_roles = RetirementPlan::AccountRoles.new(@retirement_plan, balance_sheet: @balance_sheet, as_of: @as_of)
    # Medians and converted balances are not free, so they wait for a saved plan.
    @outlook = RetirementPlan::Outlook.new(@retirement_plan, as_of: @as_of) if @retirement_plan.persisted?
    @projected_net_worth = @outlook&.net_worth(balance_sheet: @balance_sheet)
    @breadcrumbs = [ [ t("breadcrumbs.planning"), nil ] ]
  end
end
