# A step of the plan with its own page in Planning's menu: a list beside a
# chart, both of one reference date.
module PlanningSection
  extend ActiveSupport::Concern

  include RetirementPlanScoped

  included do
    before_action :require_preview_features!
    before_action :enter_planning_mode
    before_action :set_retirement_plan
    before_action :set_section
  end

  def show
  end

  private
    def set_section
      @as_of = Date.current
      @outlook = RetirementPlan::Outlook.new(@retirement_plan, as_of: @as_of) if @retirement_plan.persisted?
      @breadcrumbs = [ [ t("breadcrumbs.planning"), planning_root_path ], [ t("breadcrumbs.planning_#{section_name}"), nil ] ]
    end

    # What its name in the breadcrumbs goes by.
    def section_name
      controller_name
    end

    def balance_sheet
      Current.family.balance_sheet
    end
end
