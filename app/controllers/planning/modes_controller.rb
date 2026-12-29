# The Everyday | Planning switch in the top bar.
class Planning::ModesController < ApplicationController
  before_action :require_preview_features!

  # The switch is a link that Turbo turns into a PATCH. Clicked before the
  # page's scripts have loaded, it arrives as a plain visit, which switches too.
  def show
    switch(remember: !planning_prefetch_request?)
  end

  def update
    switch
  end

  private
    def switch(remember: true)
      planning = params[:mode] == "planning"
      Current.user.update_planning_mode(planning) if remember

      redirect_to planning ? planning_root_path : root_path, status: :see_other
    end
end
