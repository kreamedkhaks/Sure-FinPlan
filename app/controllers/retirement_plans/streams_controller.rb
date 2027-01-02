# The spending and income a user's retirement plan draws on. Always within
# the signed-in user's own plan: a stream id from anyone else's plan is not
# found.
class RetirementPlans::StreamsController < ApplicationController
  include RetirementPlanScoped, StreamExtensions

  before_action :require_preview_features!
  before_action :set_retirement_plan
  before_action :set_stream, only: %i[edit update destroy]

  # What to add, before anything is entered.
  def choose
    @side = params[:side] == "income" ? :income : :spending
  end

  def new
    @stream = @retirement_plan.streams.new(kind: params[:kind].presence_in(RetirementPlan::Stream::KINDS) || "expense", indexed: true)
    preset = RetirementPlan::Preset.find(params[:preset])
    preset&.apply(@stream, outlook: saved_outlook)
    prefill_income(params[:income_type].presence_in(RetirementPlan::Stream::INCOME_TYPES) || "salary") if @stream.income? && preset.nil?
    prefill_pay if @stream.taxed?
    set_page
  end

  def create
    if save_new_stream
      turbo_frame_request? ? frame_redirect_to(step_path, notice: t(".success")) : saved
    else
      set_page
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    set_page
  end

  # The step's chart with the changes in the panel, saved nowhere, against the
  # plan as it was saved. A change that can't be drawn leaves the saved one.
  def preview
    @stream = previewed_stream
    @stream.assign_attributes(stream_params)
    @stream.name = t("planning.panel.unnamed") if @stream.name.blank?
    @saved = saved_outlook

    if @stream.valid?
      @outlook = RetirementPlan::Outlook.new(@retirement_plan, as_of: @saved.as_of)
      @errors = []
      # Put back as it was, there is nothing to draw beside it.
      @saved = nil unless @stream.changed_for_autosave?
    else
      @errors = @stream.errors.full_messages
      @outlook, @saved = @saved, nil
    end
  end

  def update
    if save_stream { @stream.update(stream_params) }
      saved
    else
      set_page
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @stream.destroy!
    redirect_to step_path, status: :see_other, notice: t(".success")
  end

  private
    # The line is open on its step's page, a planning page like any other.
    def set_page
      enter_planning_mode
      @planning_step = step_path
      @outlook = saved_outlook
      side = @stream.taxed? ? "incomes" : "expenses"
      @breadcrumbs = [ [ t("breadcrumbs.planning"), planning_root_path ], [ t("breadcrumbs.planning_#{side}"), step_path ], [ @stream.name_was || t("planning.panel.unnamed"), nil ] ]
    end

    # Read again, so nothing entered here is in it.
    def saved_outlook
      @saved_outlook ||= begin
        plan = @retirement_plan.new_record? ? RetirementPlan.for(Current.user) : Current.user.retirement_plans.find(@retirement_plan.id)
        RetirementPlan::Outlook.new(plan, as_of: Date.current)
      end
    end

    # One of the plan's own lines, so the plan is drawn with what is entered. A
    # line still to be added needs an id to be told apart by.
    def previewed_stream
      return @retirement_plan.streams.new(id: SecureRandom.uuid, source: "manual") if params[:id].nil?

      @retirement_plan.streams.load.find { |stream| stream.id == params[:id] } || raise(ActiveRecord::RecordNotFound)
    end

    def saved
      redirect_to step_path, status: :see_other, notice: t(".success")
    end

    # The step of the plan the line is on, which its kind decides.
    def step_path
      @stream.taxed? ? planning_income_path : planning_expenses_path
    end

    def prefill_income(type)
      @stream.income_type = type
      @stream.default_span
    end

    # A plan reading income from transactions carries its raises and part-time
    # years itself; its salary takes them over.
    def prefill_pay
      @stream.tax_rate_percent = nil
      return if @retirement_plan.own_income? || !@stream.salary?

      @stream.growth_rate = @retirement_plan.pay_growth_rate
      @stream.assign_attributes(@retirement_plan.slice(:part_time_share, :part_time_from, :part_time_to))
    end

    # A salary is the user's pay, which their transactions already show, so
    # with one the plan goes by its own income alone. The assets are converted
    # before the transaction, as in RetirementPlan::Inputs#save.
    def save_stream
      @retirement_plan.convert_assets(as_of: Date.current) if !@retirement_plan.own_income? && "salary".in?(stream_params.values_at(:preset, :income_type))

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

    # An amount sent back as it was shown is not a new one, which would be in
    # the money of today: a share of a yearly amount is shown to the cent. Nor is
    # a preset that only goes by what the line already is, unless its name, which
    # says so, changes.
    def stream_params
      entered = permitted_params
      return entered unless @stream&.persisted?

      frequency = entered[:frequency] || entered.fetch(:amount_period, @stream.frequency)
      entered = entered.except(:amount) if helpers.plan_number(@stream.amount) == entered[:amount] && frequency == @stream.frequency
      entered = entered.except(:preset) if @stream.preset.nil? && entered[:preset] == RetirementPlan::Preset.for(@stream).key && entered[:name] == @stream.name
      entered
    end

    def permitted_params
      params.require(:retirement_plan_stream).permit(:kind, :preset, :frequency, :name, :amount, :amount_period, :annual_amount, :start_year, :end_year, :start_month, :end_month,
                                                      :start_anchor, :start_edge, :start_offset_years, :end_anchor, :end_edge, :end_offset_years, :every_years, :indexed, :growth_rate_percent,
                                                      :flexibility, :flexible_percent, :income_type, :earner, :bonus, :bonus_kind, :include_bonus, :tax_rate_percent, :chosen_tax_rate_percent,
                                                      :part_time_share_percent, :part_time_from, :part_time_to,
                                                      :part_time_from_month, :part_time_to_month, :part_time_from_anchor, :part_time_to_anchor,
                                                      contributions_attributes: %i[id _destroy account_id funding own_rate_percent employer_rate_percent limit_kind yearly_limit roth_employer roth_catch_up])
    end
end
