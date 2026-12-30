# The spending and income a user's retirement plan draws on. Always within
# the signed-in user's own plan: a stream id from anyone else's plan is not
# found.
class RetirementPlans::StreamsController < ApplicationController
  include RetirementPlanScoped

  before_action :require_preview_features!
  before_action :set_retirement_plan
  before_action :set_stream, only: %i[edit update destroy]

  def new
    @stream = @retirement_plan.streams.new(kind: params[:kind].presence_in(RetirementPlan::Stream::KINDS) || "expense", indexed: true)
    prefill_income(params[:income_type].presence_in(RetirementPlan::Stream::INCOME_TYPES) || "salary") if @stream.income?
  end

  def create
    if save_new_stream
      saved
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if save_stream { @stream.update(stream_params) }
      saved
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @stream.destroy!
    redirect_to planner_path, status: :see_other, notice: t(".success")
  end

  private
    # Saved from the modal: a refusal re-renders the form inside it, and a
    # save sends the planner back to itself.
    def saved
      respond_to do |format|
        format.html { redirect_to planner_path, notice: t(".success") }
        format.turbo_stream do
          flash[:notice] = t(".success")
          render turbo_stream: turbo_stream.action(:redirect, planner_path)
        end
      end
    end

    # Back to where the line was opened: the overview, the page of its side, or
    # the planner with its panel open on that side.
    def planner_path
      side = @stream.taxed? ? :income : :spending
      pages = { income: planning_income_path, spending: planning_expenses_path }
      from = url_from(request.referer)&.then { |url| URI(url).path }
      return url_from(request.referer) if from == planning_root_path

      from.in?(pages.values) ? pages.fetch(side) : retirement_plan_path(tab: side)
    end

    # A plan reading income from transactions carries its raises and part-time
    # years itself; its salary takes them over.
    def prefill_income(type)
      @stream.income_type = type
      @stream.tax_rate_percent = nil
      @stream.default_span
      return if @retirement_plan.own_income? || !@stream.salary?

      @stream.growth_rate = @retirement_plan.pay_growth_rate
      @stream.assign_attributes(@retirement_plan.slice(:part_time_share, :part_time_from, :part_time_to))
    end

    # A salary is the user's pay, which their transactions already show, so
    # with one the plan goes by its own income alone. The assets are converted
    # before the transaction, as in RetirementPlan::Inputs#save.
    def save_stream
      @retirement_plan.convert_assets(as_of: Date.current) if !@retirement_plan.own_income? && stream_params[:income_type] == "salary"

      RetirementPlan.transaction do
        yield || raise(ActiveRecord::Rollback)
        @retirement_plan.start_own_income!(as_of: Date.current) if @stream.salary? && !@retirement_plan.own_income?
        true
      end
    end

    # A user's first stream also saves their plan. One transaction, so an
    # invalid stream leaves no empty plan behind. Two first saves at once
    # race on the one-main-plan-per-user index; the one that loses adds its
    # stream to the plan the other created.
    def save_new_stream
      save_stream do
        @retirement_plan.save! if @retirement_plan.new_record?
        @stream = @retirement_plan.streams.new(stream_params.merge(source: "manual"))
        @stream.save
      end
    rescue ActiveRecord::RecordNotUnique
      raise unless @retirement_plan.new_record?

      @retirement_plan = RetirementPlan.find_by!(user: Current.user, main: true)
      retry
    end

    def set_stream
      @stream = @retirement_plan.streams.find(params[:id])
    end

    def stream_params
      params.require(:retirement_plan_stream).permit(:kind, :name, :amount, :amount_period, :annual_amount, :start_year, :end_year, :start_month, :end_month,
                                                      :start_anchor, :start_edge, :start_offset_years, :end_anchor, :end_edge, :end_offset_years, :every_years, :indexed, :growth_rate_percent,
                                                      :income_type, :earner, :tax_rate_percent, :chosen_tax_rate_percent,
                                                      :contribution_rate_percent, :match_rate_percent, :match_up_to_percent, :part_time_share_percent, :part_time_from, :part_time_to,
                                                      :part_time_from_month, :part_time_to_month)
    end
end
