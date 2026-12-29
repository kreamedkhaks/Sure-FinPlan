# Sure's two modes: everyday, and planning, which swaps the navigation for the
# planning pages. The mode is remembered per user, so opening an account from
# a planning page stays in planning. Ships behind the preview features gate.
module PlanningModeable
  extend ActiveSupport::Concern

  included do
    helper_method :planning_mode?, :planning_page?
  end

  def planning_mode?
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

    def planning_prefetch_request?
      %w[Purpose Sec-Purpose X-Sec-Purpose].any? { |header| request.headers[header].to_s.match?(/prefetch|prerender/i) }
    end
end
