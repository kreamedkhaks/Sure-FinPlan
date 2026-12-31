# The milestones of the plan being worked on. Always within one of the
# signed-in user's own plans: anyone else's milestone is not found.
class Planning::MilestonesController < ApplicationController
  include RetirementPlanScoped

  before_action :require_preview_features!
  before_action :set_retirement_plan
  before_action :require_saved_plan, except: :index
  before_action :set_milestone, only: %i[edit update delete destroy duplicate]

  def index
    enter_planning_mode
    @breadcrumbs = [ [ t("breadcrumbs.planning"), planning_root_path ], [ t("breadcrumbs.milestones"), nil ] ]
    @outlook = RetirementPlan::Outlook.new(@retirement_plan, as_of: Date.current) if @retirement_plan.persisted?
  end

  def new
    @milestone = RetirementPlan::Milestone.from_preset(@retirement_plan, params[:preset].to_s, year: Date.current.year + 1)
    set_page
  end

  # Also asked for from a line's own panel, which goes on with the new milestone.
  def create
    @milestone = @retirement_plan.custom_milestones.new(milestone_params)

    if request.format.json?
      if @milestone.save
        mark = RetirementPlans::TimelineComponent::Mark.of(@milestone.id, moments[@milestone.id], name: @milestone.name, icon: @milestone.icon)
        render json: { mark: mark.to_h, icon: helpers.icon(mark.icon, size: "xs", color: "current") }, status: :created
      else
        render json: { error: @milestone.errors.full_messages.to_sentence }, status: :unprocessable_entity
      end
    elsif @milestone.save
      saved t(".success", name: @milestone.name)
    else
      set_page
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    set_page
  end

  # The plan with the changes in the panel, saved nowhere, against the plan as it
  # was saved. A change that can't be drawn leaves the saved one.
  def preview
    milestones = @retirement_plan.custom_milestones.load
    @milestone = params[:id] ? milestones.find { |milestone| milestone.id == params[:id] } : milestones.build
    raise ActiveRecord::RecordNotFound if @milestone.nil?

    @milestone.assign_attributes(milestone_params)
    @milestone.name = t("planning.panel.unnamed") if @milestone.name.blank?
    @saved = saved_outlook

    if @milestone.valid?
      @outlook = RetirementPlan::Outlook.new(@retirement_plan, as_of: @saved.as_of)
      @errors = []
    else
      @errors = @milestone.errors.full_messages
      @outlook, @saved = @saved, nil
    end
  end

  def update
    if @milestone.update(milestone_params)
      saved t(".success", name: @milestone.name)
    else
      set_page
      render :edit, status: :unprocessable_entity
    end
  end

  def duplicate
    copy = @milestone.duplicate!
    redirect_to planning_milestones_path(plan_id: @retirement_plan.id), status: :see_other, notice: t(".success", name: copy.name)
  end

  # Asks first, naming everything tied to it.
  def delete
    @moment = moments[@milestone.id]
  end

  def destroy
    @moment = (all = moments)[@milestone.id]

    if @milestone.remove(all)
      saved t(".success", name: @milestone.name)
    else
      render :delete, status: :unprocessable_entity
    end
  end

  private
    # The milestone is open on the milestones' page, a planning page like any other.
    def set_page
      enter_planning_mode
      @planning_step = planning_milestones_path
      @outlook = saved_outlook
      @breadcrumbs = [ [ t("breadcrumbs.planning"), planning_root_path ], [ t("breadcrumbs.milestones"), planning_milestones_path ], [ @milestone.name_was.presence || t("planning.panel.unnamed"), nil ] ]
    end

    # Read again, so nothing entered here is in it.
    def saved_outlook
      RetirementPlan::Outlook.new(Current.user.retirement_plans.find(@retirement_plan.id), as_of: Date.current)
    end

    def moments
      @retirement_plan.milestone_moments(as_of: Date.current)
    end

    def require_saved_plan
      raise ActiveRecord::RecordNotFound if @retirement_plan.new_record?
    end

    def set_milestone
      @milestone = @retirement_plan.custom_milestones.find(params[:id])
    end

    # Deleting is asked in a modal, whose frame a plain redirect would stay in.
    def saved(notice)
      path = planning_milestones_path(plan_id: @retirement_plan.id)
      respond_to do |format|
        format.html { redirect_to path, status: :see_other, notice: notice }
        format.turbo_stream do
          flash[:notice] = notice
          render turbo_stream: turbo_stream.action(:redirect, path)
        end
      end
    end

    def milestone_params
      params.require(:milestone).permit(
        :name, :preset, :icon, :notes, :active, :show_on_chart, :warn_if_never, :tax_state, :tax_place, :tax_local_rate_percent,
        criteria_attributes: %i[id _destroy joiner subject operator year month age other_anchor offset_years measure target amount]
      )
    end
end
