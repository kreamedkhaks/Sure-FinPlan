class Planning::PurchasesController < ApplicationController
  include RetirementPlanScoped, StreamExtensions

  before_action :require_preview_features!
  before_action :enter_planning_mode
  before_action :set_retirement_plan
  before_action :require_plan
  before_action :set_purchase, only: %i[edit update destroy]

  def new
    if params[:mode].in?(%w[owned future])
      @owned = params[:mode] == "owned"
      return render :choose
    end

    vehicle = params[:kind] == "vehicle"
    preset = RetirementPlan::AssetPreset.find(params[:preset])
    @purchase = @retirement_plan.purchases.build(kind: vehicle ? "vehicle" : "home",
      growth: vehicle ? -15 : 3, term: vehicle ? 5 : 30, buy_on: Date.current.next_year.beginning_of_month)
    @purchase.assign_attributes(preset.defaults) if preset
    render :form
  end

  def create
    @purchase = @retirement_plan.purchases.build(purchase_params)
    save_purchase
  end

  def edit
    render :form
  end

  def update
    @purchase.assign_attributes(purchase_params.except(:kind))
    save_purchase
  end

  def destroy
    @purchase.destroy!
    redirect_to assets_path, status: :see_other, notice: t(".success", name: @purchase.name)
  end

  private
    def require_plan
      redirect_to planning_setup_path unless @retirement_plan.persisted?
    end

    def set_purchase
      @purchase = @retirement_plan.purchases.find(params[:id])
    end

    def purchase_params
      fields = params.require(:purchase).permit(:kind, :name, :buy_on, :buy_anchor, :sell_anchor, :repeat_until_anchor, :price, :loan, :apr, :term,
        :growth, :closing_cost, :annual_cost, :sell_on, :selling_cost, *RetirementPlan::Purchase::OPTIONS)
      # HTML month controls omit the day required by Active Record's date type.
      %i[buy_on sell_on].each do |field|
        fields[field] = "#{fields[field]}-01" if fields[field].to_s.match?(/\A\d{4}-\d{2}\z/)
      end
      fields
    end

    def save_purchase
      if @purchase.save
        frame_redirect_to assets_path, notice: t(".success", name: @purchase.name)
      else
        render :form, status: :unprocessable_entity
      end
    end

    def assets_path
      planning_assets_path(plan_id: @retirement_plan.id)
    end
end
