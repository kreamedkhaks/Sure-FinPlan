# How the plan treats one account: its growth, its fee and when its money can
# be used. Found by the account, which has no setting until one is saved.
class Planning::AccountSettingsController < ApplicationController
  include PlanningAccountSaves

  before_action :set_account, except: :create

  # Fills in the suggested settings of every account without its own.
  def create
    save_new_plan
    changed = @retirement_plan.suggest_account_settings!
    redirect_to planning_accounts_path, status: :see_other, notice: changed.zero? ? t(".none") : t(".success", count: changed)
  end

  def edit
    @setting = @retirement_plan.account_setting_for(@account)
    set_page
  end

  # The accounts' chart with the changes in the panel, saved nowhere.
  def preview
    @setting = @retirement_plan.account_settings.load.find { |setting| setting.account_id == @account.id } || @retirement_plan.account_settings.build
    @setting.account = @account
    @setting.assign_attributes(setting_params)
    @saved = saved_outlook

    if @setting.valid?
      @outlook = RetirementPlan::Outlook.new(@retirement_plan, as_of: @saved.as_of)
      @errors = []
    else
      @errors = @setting.errors.full_messages
      @outlook, @saved = @saved, nil
    end
    set_account_roles
  end

  def update
    save_new_plan
    @setting = @retirement_plan.account_setting_for(@account)

    if @setting.update(setting_params)
      redirect_to planning_accounts_path, status: :see_other, notice: t(".success", account: @account.name)
    else
      set_page
      render :edit, status: :unprocessable_entity
    end
  end

  # Back to the plan's rate, open and without a fee.
  def destroy
    @retirement_plan.account_settings.where(account_id: @account.id).destroy_all
    redirect_to planning_accounts_path, status: :see_other, notice: t(".success", account: @account.name)
  end

  private
    def set_page
      set_account_page(step: planning_accounts_path, breadcrumb: t("breadcrumbs.accounts"))
    end

    def setting_params
      params.require(:retirement_plan_account_setting).permit(:growth_rate_percent, :fee_rate_percent, :access, :access_age, :penalty_rate_percent, :owner, :paid_in, :dividend_rate_percent)
    end
end
