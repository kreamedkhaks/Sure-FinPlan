class RetirementPlansController < ApplicationController
  include RetirementPlanScoped

  before_action :require_preview_features!
  before_action :enter_planning_mode, only: :show
  before_action :set_retirement_plan
  helper_method :ticked_funding_account_ids

  # One reference date for every figure on the page.
  def show
    @as_of = Date.current
    @streams = @retirement_plan.persisted? ? @retirement_plan.streams.includes(:start_milestone, :end_milestone, :account).order(:kind, :start_year, :name) : RetirementPlan::Stream.none

    @home_ids = @retirement_plan.homes.map(&:id)
    @homes_without_costs = @retirement_plan.homes_without_costs

    outlook = RetirementPlan::Outlook.new(@retirement_plan, as_of: @as_of)
    @solution = outlook.solution
    @simulation = outlook.simulation
    @moments = @simulation ? @simulation.moments : @retirement_plan.milestone_moments(as_of: @as_of)
    @milestones = outlook.milestones
    @fi_number = outlook.fi_number if @milestones.any?
    @unconverted = outlook.unconverted
    @spending = outlook.spending

    @breadcrumbs = [ [ t("breadcrumbs.planning"), planning_root_path ], [ t("breadcrumbs.retirement_plan"), nil ] ]
    # The run is its own lazy frame (#monte_carlo), so only whether there is
    # one to show is decided here: a saved plan with a
    # retirement year to run to.
    @monte_carlo_available = @retirement_plan.persisted? && (@simulation.present? || @solution.present?)
  end

  # The Monte Carlo section's frame, run inline and cached. Only the
  # signed-in user's own saved plan: without one there is nothing to run.
  def monte_carlo
    raise ActiveRecord::RecordNotFound unless @retirement_plan.persisted?

    @monte_carlo = RetirementPlan::MonteCarloCache.fetch(@retirement_plan, as_of: frame_as_of)
  end

  # The chart's frame: the chart again, with the range its simulated markets
  # fall in.
  def chart
    raise ActiveRecord::RecordNotFound unless @retirement_plan.persisted?

    as_of = frame_as_of
    @outlook = RetirementPlan::Outlook.new(@retirement_plan, as_of: as_of)
    @range = RetirementPlan::MonteCarloCache.range(@retirement_plan, as_of: as_of) if @outlook.simulation
  end

  def edit
    set_projection
  end

  # Saved from the modal: a refusal re-renders the form inside it, and a
  # save sends the page that opened it back to itself.
  def update
    if save_settings
      respond_to do |format|
        format.html { redirect_back_or_to retirement_plan_path, notice: t(".success") }
        format.turbo_stream do
          flash[:notice] = t(".success")
          render turbo_stream: turbo_stream.action(:redirect, request.referer || retirement_plan_path)
        end
      end
    else
      set_projection
      render :edit, status: :unprocessable_entity
    end
  end

  private
    # Seeded after a save, never on a page view, and only the first time. The
    # settings, the funding accounts and the seeding commit together, so a
    # failure part-way leaves none of them behind. Two saves of a saved plan
    # at once queue on its row lock, so the second replaces the first's
    # funding links rather than adding to them; the lock reloads, so it is
    # taken before the settings are assigned, and the assets are converted
    # before it, so a provider call for a missing rate is not made under it.
    # Two first saves at once race on the one-main-plan-per-user index; the one
    # that loses saves onto the plan the other created.
    def save_settings
      as_of = Date.current
      @retirement_plan.convert_assets(as_of: as_of)

      RetirementPlan.transaction do
        @retirement_plan.lock!
        @retirement_plan.update(retirement_plan_params) || raise(ActiveRecord::Rollback)
        replace_funding_links
        @retirement_plan.seed_streams!(as_of: as_of)
        true
      end
    rescue ActiveRecord::RecordNotUnique
      raise unless @retirement_plan.new_record?

      @retirement_plan = RetirementPlan.find_by!(user: Current.user, main: true)
      retry
    end

    # The figures behind the savings rate, which the form shows beside it.
    def set_projection
      @projection = @retirement_plan.savings_projection(as_of: Date.current)
    end

    # The page's own date, passed in the frame's URL, so the run matches the
    # figures beside it when the frame loads after midnight. Only today or
    # yesterday: anything else, or nothing, is today.
    def frame_as_of
      date = Date.iso8601(params[:as_of].to_s)
      date.between?(Date.yesterday, Date.current) ? date : Date.current
    rescue Date::Error
      Date.current
    end

    # The form always sends the list, with a blank entry so that none ticked
    # still arrives and returns the plan to the default set. A save without
    # it leaves the links alone. Only accounts the plan can draw on are
    # linked; any other id is dropped.
    def replace_funding_links
      ids = params.dig(:retirement_plan, :funding_account_ids)
      return unless ids.is_a?(Array)

      @retirement_plan.funding_links.destroy_all
      @retirement_plan.eligible_funding_accounts.where(id: ids.compact_blank).find_each do |account|
        @retirement_plan.funding_links.create!(account: account)
      end
    end

    # The accounts the form shows ticked: the submitted ones when a refused
    # save re-renders it, otherwise the linked ones.
    def ticked_funding_account_ids
      submitted = params.dig(:retirement_plan, :funding_account_ids)
      submitted.is_a?(Array) ? submitted.compact_blank : @retirement_plan.funding_links.map(&:account_id)
    end

    def retirement_plan_params
      params.require(:retirement_plan).permit(
        :safe_withdrawal_rate_percent, :expected_annual_return_percent, :savings_rate_percent, :retirement_date,
        :birth_year, :end_age, :inflation_rate_percent, :mode,
        :return_volatility_percent, :success_target_percent,
        :pay_growth_rate_percent, :part_time_share_percent, :part_time_from, :part_time_to,
        :tax_by_bracket, :tax_joint, :tax_state, :tax_place, :tax_local_rate_percent,
        *RetirementPlan::TypeGrowth::STORED.map { |type| :"#{type}_growth_rate_percent" }
      )
    end
end
