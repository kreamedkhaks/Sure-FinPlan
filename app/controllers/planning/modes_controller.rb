# The Everyday | Planning switch in the top bar.
class Planning::ModesController < ApplicationController
  before_action :require_preview_features!

  def update
    planning = params[:mode] == "planning"
    Current.user.update_planning_mode(planning)

    redirect_to planning ? planning_root_path : root_path, status: :see_other
  end
end
