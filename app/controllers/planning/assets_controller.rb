# What the user owns and owes beside the savings that fund the plan.
class Planning::AssetsController < ApplicationController
  include PlanningSection

  def show
    return if @outlook.nil?

    @account_roles = @outlook.account_roles(balance_sheet: balance_sheet)
    @net_worth = @outlook.net_worth(balance_sheet: balance_sheet)
    @estate = @outlook.estate(balance_sheet: balance_sheet)
  end
end
