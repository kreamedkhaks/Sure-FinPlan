class RetirementPlansController < ApplicationController
  include RetirementPlanScoped

  # What the plan takes for granted, each on a page with only its own inputs
  # and figures. Without one, the page is the planner.
  TOPICS = %w[chance taxes growth].freeze

  before_action :require_preview_features!
  before_action :enter_planning_mode, only: :show
  before_action :set_retirement_plan
  before_action :set_topic, only: %i[show preview update]
  before_action :leave_session_alone, only: %i[monte_carlo chart]

  # One reference date for every figure on the page.
  def show
    set_page
  end

  # The plan with the changes in the panel, saved nowhere, against the saved
  # one. With nothing changed, or something that can't be, the plan as it is.
  def preview
    @as_of = Date.current
    @saved = outlook_of(@retirement_plan.new_record? ? RetirementPlan.for(Current.user) : Current.user.retirement_plans.find(@retirement_plan.id))
    inputs = submitted_inputs.apply

    if !inputs.valid?
      @errors = inputs.error_messages
      @outlook = @saved
    elsif params.key?(:retirement_plan) || params.key?(:streams)
      @outlook = outlook_of(@retirement_plan)
    else
      @outlook = @saved
    end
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

  # One year of the plan month by month, in a dialog.
  def months
    raise ActiveRecord::RecordNotFound unless @retirement_plan.persisted?

    set_year
  end

  # How one year of the plan comes to its tax, in a dialog.
  def tax_year
    raise ActiveRecord::RecordNotFound unless @retirement_plan.persisted? && @retirement_plan.bracket_taxes?

    set_year
    @tax_year = @outlook.simulation.tax_year(@year) || raise(ActiveRecord::RecordNotFound)
  end

  # The changes in the panel, kept. One refused leaves the page as it was
  # saved, and the panel puts back what was entered.
  def update
    if save_inputs
      redirect_back_or_to (@planning_step || retirement_plan_path), status: :see_other, notice: t(".success")
    else
      enter_planning_mode
      set_page
      render :show, status: :unprocessable_entity
    end
  end

  private
    def set_topic
      @topic = params[:topic].presence_in(TOPICS)
      @planning_step = public_send(:"planning_#{@topic}_path") if @topic
    end

    def set_page
      @as_of = Date.current
      @outlook = outlook_of(@retirement_plan)
      @breadcrumbs = [ [ t("breadcrumbs.planning"), planning_root_path ], [ @topic ? t("planning.sections.#{@topic}.title") : t("breadcrumbs.retirement_plan"), nil ] ]
      # The run is its own lazy frame (#monte_carlo), so only whether there is
      # one to show is decided here: a saved plan with a
      # retirement year to run to.
      @monte_carlo_available = @topic == "chance" && @retirement_plan.persisted? && (@outlook.simulation.present? || @outlook.solution.present?)
    end

    # The year of the saved plan that a dialog is about.
    def set_year
      @as_of = frame_as_of
      @outlook = outlook_of(@retirement_plan)
      raise ActiveRecord::RecordNotFound unless @outlook.simulation

      @year = params[:year].to_i.clamp(@outlook.simulation.first_year, @outlook.simulation.last_year)
    end

    def outlook_of(plan)
      RetirementPlan::Outlook.new(plan, as_of: @as_of || Date.current)
    end

    # Two first saves at once race on the one-main-plan-per-user index; the one
    # that loses saves onto the plan the other created. A refusal goes back to
    # the plan as it was saved.
    def save_inputs
      inputs = submitted_inputs
      return true if inputs.save(as_of: Date.current)

      @errors = inputs.error_messages
      @retirement_plan = @retirement_plan.new_record? ? RetirementPlan.for(Current.user) : Current.user.retirement_plans.find(@retirement_plan.id)
      false
    rescue ActiveRecord::RecordNotUnique
      raise unless @retirement_plan.new_record?

      @retirement_plan = RetirementPlan.find_by!(user: Current.user, main: true)
      retry
    end

    def submitted_inputs
      settings = params.fetch(:retirement_plan, {}).permit(*RetirementPlan::Inputs::SETTINGS, *RetirementPlan::Inputs::RETIREMENT, RetirementPlan::Inputs::ALLOCATION)
      lines = params.slice(:streams).permit(streams: {}).to_h.fetch(:streams, {}).select { |_, line| line.is_a?(Hash) }
      RetirementPlan::Inputs.new(@retirement_plan, settings: settings, streams: lines.transform_values { |line| line.slice(*RetirementPlan::Inputs::STREAM) })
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
end
