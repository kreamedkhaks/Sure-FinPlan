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
  end

  def update
    save_new_plan
    @setting = @retirement_plan.account_setting_for(@account)

    if @setting.update(setting_params)
      saved t(".success", account: @account.name)
    else
      render :edit, status: :unprocessable_entity
    end
  end

  # Back to the plan's rate, open and without a fee.
  def destroy
    @retirement_plan.account_settings.where(account_id: @account.id).destroy_all
    saved t(".success", account: @account.name)
  end

  private
    # Saved from the modal, so the page around it, any that lists accounts, has to
    # be sent back to itself.
    def saved(notice)
      respond_to do |format|
        format.html { redirect_back_or_to planning_accounts_path, status: :see_other, notice: notice }
        format.turbo_stream do
          flash[:notice] = notice
          render turbo_stream: turbo_stream.action(:redirect, url_from(request.referer) || planning_accounts_path)
        end
      end
    end

    def setting_params
      params.require(:retirement_plan_account_setting).permit(:growth_rate_percent, :fee_rate_percent, :access, :access_age, :penalty_rate_percent, :owner, :paid_in, :dividend_rate_percent)
    end
end
