# What saving something about a plan's accounts has in common.
module PlanningAccountSaves
  extend ActiveSupport::Concern
  include RetirementPlanScoped

  included do
    before_action :require_preview_features!
    before_action :set_retirement_plan
  end

  private
    # An account's settings can be the first thing a user saves about their plan.
    def save_new_plan
      @retirement_plan = RetirementPlan.create_or_find_by!(user: Current.user, main: true) if @retirement_plan.new_record?
    end

    def set_account
      @account = @retirement_plan.eligible_funding_accounts.find(params[:id])
    end
end
