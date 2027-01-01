# Something the user owns or owes that doesn't fund their plan, added or changed
# beside the assets' chart. Found by its account. A property has more to it, and
# opens as a home once it is there.
class Planning::BelongingsController < ApplicationController
  include PlanningAccountSaves, StreamExtensions

  before_action :require_account_creation!, only: %i[choose new create]
  before_action :set_account, only: %i[edit update]

  # What to add, before anything is entered.
  def choose
  end

  def new
    @belonging = belonging(kind: RetirementPlan::Belonging.kind(params[:kind]) || RetirementPlan::Belonging::KINDS.first)
    if (asset = RetirementPlan::AssetPreset.find(params[:preset])) && asset.owned_kind == @belonging.kind.key
      @belonging.name = asset.name
      @belonging.subtype = { "rental" => "investment_property", "commercial" => "commercial", "building" => "commercial" }[asset.key]
      return render :owned
    end
    @belonging.name = nil if @belonging.kind.key == "other_debt"
    set_page
  end

  def create
    save_new_plan
    @belonging = belonging(kind: entered_kind, **entered)

    if @belonging.save
      # The dialog's form stays in its frame, so that a mistake is shown over the page.
      frame_redirect_to after_adding, notice: t(".success", name: @belonging.name)
    elsif params[:owned] == "1"
      render :owned, status: :unprocessable_entity
    else
      set_page
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    return redirect_to edit_planning_home_path(@account, plan_id: params[:plan_id]) if @account.property?

    @belonging = belonging(account: @account)
    set_page
  end

  # The assets' chart with the changes in the panel, saved nowhere.
  def preview
    set_account if params[:id]
    @belonging = @account ? belonging(account: @account, **entered) : belonging(kind: entered_kind, **entered)
    @belonging.name = t("planning.panel.unnamed") if @belonging.name.blank?
    @saved = saved_outlook

    if @belonging.valid?
      @belonging.apply
      @outlook = RetirementPlan::Outlook.new(@retirement_plan, as_of: @saved.as_of)
      @changed = @belonging.account
      @errors = []
    else
      @errors = @belonging.errors.full_messages
      @outlook, @saved = @saved, nil
    end
    set_account_roles(changed: @changed)
  end

  def update
    return unless require_account_permission!(@account, redirect_path: planning_assets_path)

    @belonging = belonging(account: @account, **entered)
    if @belonging.save
      redirect_to planning_assets_path, status: :see_other, notice: t(".success", name: @belonging.name)
    else
      set_page
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def set_account
      @account = @retirement_plan.belongings.find(params[:id])
    end

    def belonging(**options)
      RetirementPlan::Belonging.new(plan: @retirement_plan, user: Current.user, **options)
    end

    # A home's growth and costs come next, unless it is land or such.
    def after_adding
      @belonging.kind.key == "home" ? edit_planning_home_path(@belonging.account, plan_id: params[:plan_id]) : planning_assets_path(plan_id: params[:plan_id])
    end

    def set_page
      @account = @belonging.account
      set_account_page(step: planning_assets_path, breadcrumb: t("breadcrumbs.planning_assets"))
    end

    def require_account_creation!
      return if AccountPolicy.new(Current.user, Account).create?

      redirect_to planning_assets_path, alert: t("accounts.not_authorized")
    end

    def entered_kind
      RetirementPlan::Belonging.kind(params.dig(:retirement_plan_belonging, :kind)) || raise(ActiveRecord::RecordNotFound)
    end

    def entered
      params.require(:retirement_plan_belonging).permit(:name, :value, :original_price, :purchased_on, :subtype, :interest_rate, :years_left, :repayments).to_h.symbolize_keys.tap do |fields|
        # A month is chosen, and the account's history starts on its first day.
        fields[:purchased_on] += "-01" if fields[:purchased_on].to_s.match?(/\A\d{4}-\d{2}\z/)
      end
    end
end
