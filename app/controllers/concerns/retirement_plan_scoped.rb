# The plan a planning page works on: the one its URL names, or the one the
# user last chose. Always one of the signed-in user's own. Forms and links
# name it, so a page left open saves to the plan it shows, whichever has been
# chosen since.
module RetirementPlanScoped
  extend ActiveSupport::Concern

  private
    def set_retirement_plan
      @retirement_plan = if params[:plan_id].present?
        Current.user.retirement_plans.find(params[:plan_id])
      else
        RetirementPlan.selected_for(Current.user)
      end
    end

    # For a frame that loads beside its page. The session is a cookie, so an
    # answer that comes back late would replace a newer one, and take the notice
    # of a save made in the meantime with it.
    def leave_session_alone
      request.session_options[:skip] = true
    end
end
