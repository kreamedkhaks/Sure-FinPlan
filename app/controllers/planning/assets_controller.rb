# What the user owns and owes beside the savings that fund the plan.
class Planning::AssetsController < ApplicationController
  include PlanningSection

  def show
    return if @outlook.nil?

    @account_roles = RetirementPlan::AccountRoles.new(@retirement_plan, balance_sheet: balance_sheet, as_of: @as_of)
    @net_worth = @outlook.net_worth(balance_sheet: balance_sheet)
    @estate = @outlook.estate(balance_sheet: balance_sheet)
  end
end
