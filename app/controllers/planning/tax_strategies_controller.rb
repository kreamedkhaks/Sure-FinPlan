# The plan's tax strategy: setting one up, what it changes, its settings, and
# the search for the best one.
class Planning::TaxStrategiesController < ApplicationController
  include TaxStrategySection

  # The ways to set one up, each its own screens.
  PATHS = %w[new common optimize].freeze
  # The settings that are several values.
  LISTS = [ "withdrawal_order", *RetirementPlan::TaxStrategies::ACCOUNT_LISTS ].freeze

  before_action :require_plan, except: %i[show setup]
  before_action :set_search, only: %i[search results]
  before_action :leave_session_alone, only: %i[impact chance results]

  def show
    set_paths(@retirement_plan.without_strategy) if shown_strategy?
  end

  def setup
    @path = params[:path].presence_in(PATHS)
  end

  # Its settings, over the page.
  def edit
  end

  def update
    @retirement_plan.assign_attributes(strategy_params)
    if @retirement_plan.valid?
      open_draft(strategy_params)
      redirect_to planning_tax_strategy_path, status: :see_other, notice: t(".success")
    elsif params[:editing]
      render :edit, status: :unprocessable_entity
    else
      @path = "new"
      render :setup, status: :unprocessable_entity
    end
  end

  # One of the charts, or what the strategy does to the chance of success, each
  # in its own frame.
  def impact
    set_paths(@retirement_plan.without_strategy)
    set_impact
  end

  def chance
    @chances = [ @retirement_plan, @retirement_plan.without_strategy ].map { |plan| RetirementPlan::MonteCarloCache.success_rate(plan, as_of: @as_of) }
  end

  def search
  end

  # A few seconds of the search, in a frame that asks again until it is done.
  def results
    saved = @retirement_plan.with_saved_strategy(as_of: @as_of)
    @results = RetirementPlan::OptimizerCache.advance(saved, goal: @goal, depth: @depth, balance_sheet: balance_sheet, as_of: @as_of)
    @optimizer = RetirementPlan::Optimizer.new(saved, goal: @goal, depth: @depth, balance_sheet: balance_sheet, as_of: @as_of)
  end

  # The common strategies side by side.
  def compare
    return if @outlook.simulation.nil?

    optimizer = RetirementPlan::Optimizer.new(@retirement_plan, balance_sheet: balance_sheet, as_of: @as_of, outlook: @outlook)
    return unless optimizer.possible?

    @without, @current = optimizer.without_strategy, (optimizer.current if @retirement_plan.tax_strategy?)
    @common = RetirementPlan::CommonStrategies::ALL.transform_values { |settings| optimizer.attempt(settings.merge("withdrawal_order" => @retirement_plan.withdrawal_order)) }
  end

  private
    def set_search
      @goal = params[:goal].presence_in(RetirementPlan::Optimizer.goals_for(@retirement_plan)) || RetirementPlan::Optimizer::DEFAULT_GOAL
      @depth = params[:depth].presence_in(RetirementPlan::Optimizer::DEPTHS.keys) || RetirementPlan::Optimizer::DEFAULT_DEPTH
      @metric = params[:metric].presence_in(RetirementPlan::StrategyPath::METRICS.keys)
    end

    # A whole new strategy starts from none, in the plan's own withdrawal order,
    # so that nothing of the last one is left in it. Its settings change only
    # what they send.
    def strategy_params
      own = @retirement_plan.what_if? ? @retirement_plan.baseline : @retirement_plan
      none = RetirementPlan::TaxStrategies::BLANK.merge("withdrawal_order" => own.withdrawal_order)
      common = RetirementPlan::CommonStrategies::ALL[params[:common]]
      return none.merge(common) if common

      sent = params.require(:retirement_plan).permit(*RetirementPlan::TaxStrategies::FORM_FIELDS, **LISTS.index_with([]))
      LISTS.each { |list| sent[list] = sent[list].compact_blank if sent.key?(list) }
      params[:editing] ? sent : none.merge(sent.to_h)
    end
end
