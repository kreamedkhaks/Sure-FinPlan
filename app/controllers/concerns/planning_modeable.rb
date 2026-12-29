# Sure's two modes: everyday, and planning, which swaps the navigation for the
# planning pages. Each mode's own pages always show in that mode. Pages the two
# share, such as an account, keep the mode the user was last in, which is
# remembered per user. Ships behind the preview features gate.
module PlanningModeable
  extend ActiveSupport::Concern

  included do
    helper_method :planning_mode?, :planning_page?
  end

  def planning_mode?
    return false if @everyday_page

    preview_features_enabled? && (@planning_page || Current.user.planning_mode?)
  end

  # Whether this is one of planning's own pages, which are laid out on planning's
  # canvas. An everyday page opened from planning keeps its usual surface.
  def planning_page?
    planning_mode? && @planning_page.present?
  end

  private
    # A `before_action` for planning's own pages: they show the planning
    # navigation however they were reached, and a real visit is remembered.
    # Turbo prefetches a link on hover, which must not switch the mode.
    def enter_planning_mode
      return unless preview_features_enabled?

      @planning_page = true
      return if Current.user.planning_mode? || planning_prefetch_request?

      Current.user.update_planning_mode(true)
    end

    # The same for the pages in the everyday navigation: signing in, a bookmark
    # or a "Home" link can reach them while planning is still remembered. A page
    # loaded into a frame isn't a visit, so it leaves the mode alone.
    def enter_everyday_mode
      return if turbo_frame_request?

      @everyday_page = true
      return unless preview_features_enabled? && Current.user.planning_mode?

      Current.user.update_planning_mode(false) unless planning_prefetch_request?
    end

    def planning_prefetch_request?
      %w[Purpose Sec-Purpose X-Sec-Purpose].any? { |header| request.headers[header].to_s.match?(/prefetch|prerender/i) }
    end
end
