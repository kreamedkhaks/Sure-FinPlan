# One part of the plan's tax strategy on a page of its own: what it moves each
# year, and what it changes against the same strategy without it. Drawdown has
# the withdrawal order as well, which a plan has without any strategy.
class Planning::StrategyModulesController < ApplicationController
  include TaxStrategySection

  # The strategy's module each page is about.
  PAGES = { "roth_conversions" => "converts", "drawdown" => "shields", "gain_harvesting" => "harvests" }.freeze

  before_action :require_plan, except: :show

  def show
    set_paths(without_module) if shown_strategy?
  end

  # Its settings, over the page.
  def edit
    set_source_accounts
  end

  def update
    set_source_accounts
    @retirement_plan.assign_attributes(module_params)
    if @retirement_plan.valid? && sources_chosen?
      open_draft(module_params)
      redirect_to polymorphic_path([ :planning, @page.to_sym ]), status: :see_other, notice: t("planning.tax_strategies.update.success")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  # One of the charts, in its own frame.
  def impact
    set_paths(without_module)
    set_impact
  end

  # The years below them, seen one way or another, in a frame as well.
  def years
    if @module == "shields"
      @projection = @outlook.account_projection
    else
      set_paths(@retirement_plan)
      @path = @with
    end
    @view = RetirementPlans::StrategyYearsComponent::VIEWS.fetch(@module).find { |view| view == params[:view] }
  end

  private
    def set_section
      @page = PAGES.keys.find { |page| page == params[:page] }
      @module = PAGES.fetch(@page)
      super
    end

    def section_name
      @page
    end

    def without_module
      @retirement_plan.without_strategy_module(@module)
    end

    def set_source_accounts
      @source_accounts = @retirement_plan.strategy_source_accounts(@module, as_of: @as_of)
      @choosing = params[:sources] ? params[:sources] == "chosen" : @retirement_plan[account_list].present? if account_list
    end

    def prefix
      RetirementPlan::TaxStrategies::MODULE_PREFIXES.fetch(@module)
    end

    # The attribute with the accounts it draws on; nil for one without a choice.
    def account_list
      "#{prefix}_account_ids".presence_in(RetirementPlan::TaxStrategies::ACCOUNT_LISTS)
    end

    # An empty list would be read as every account.
    def sources_chosen?
      return true if !@choosing || @retirement_plan[account_list].any?

      @retirement_plan.errors.add(:base, t("planning.strategy_modules.edit.no_accounts"))
      false
    end

    def module_params
      sent = params.require(:retirement_plan).permit("strategy_#{@module}", "#{prefix}_from_age", "#{prefix}_until_age", "#{prefix}_yearly_cap", "#{prefix}_gains_limit",
                                                       *RetirementPlan::StrategyWindows::ENDS.fetch(prefix).flat_map { |name| [ "#{name}_anchor", "#{name}_year" ] })
      sent = sent.slice(*RetirementPlan::TaxStrategies::FORM_FIELDS)
      return sent unless account_list && params[:sources]

      chosen = @choosing ? @source_accounts.map(&:id) & Array(params.dig(:retirement_plan, account_list)) : []
      sent.merge(account_list => chosen)
    end
end
