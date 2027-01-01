class RetirementPlan::Purchase < ApplicationRecord
  belongs_to :retirement_plan, touch: true

  AMOUNTS = %i[market_value minimum maximum assessed_value monthly_rent monthly_dues monthly_payment].freeze
  RATES = %i[property_tax insurance maintenance improvement broker_fee assessment_cap].freeze
  OPTIONS = [ *AMOUNTS, *RATES, :preset, :usage, :rent_enabled, :repeat_gap, :repeat_scale, :repeat_until ].freeze
  store_accessor :assumptions, *OPTIONS

  validates(*AMOUNTS, numericality: { greater_than_or_equal_to: 0, less_than: 10**16 }, allow_blank: true)
  validates(*RATES, numericality: { in: 0..100 }, allow_blank: true)
  validates :repeat_gap, numericality: { only_integer: true, in: 0..100 }, allow_blank: true
  validates :repeat_scale, numericality: { in: -99..100 }, allow_blank: true
  validates :repeat_until, numericality: { only_integer: true, in: 1900..9999 }, allow_blank: true
  validates :usage, inclusion: { in: %w[personal rental secondary] }, allow_blank: true
  validates :sell_on, presence: true, if: -> { repeat_gap.present? || broker_fee.to_d.positive? }
  validate :check_assumptions

  validates :name, presence: true, length: { maximum: 80 }
  validates :kind, inclusion: { in: %w[home vehicle] }
  validates :buy_on, presence: true
  validates :sell_on, comparison: { greater_than: :buy_on }, if: -> { buy_on && sell_on }
  validates :price, numericality: { greater_than: 0 }
  validates :price, :loan, :closing_cost, :annual_cost, :selling_cost, numericality: { less_than: 10**16 }
  validates :loan, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: :price }, if: :price
  validates :closing_cost, :annual_cost, :selling_cost, numericality: { greater_than_or_equal_to: 0 }
  validates :term, numericality: { only_integer: true, in: 1..50 }
  validates :apr, numericality: { in: 0..100 }
  validates :growth, numericality: { in: -100..100 }
  validates :sell_on, presence: true, if: -> { selling_cost&.positive? || sell_on_before_type_cast.present? }
  validate :future_purchase, if: :will_save_change_to_buy_on?

  before_validation do
    self.buy_on = buy_on&.beginning_of_month
    self.sell_on = sell_on.beginning_of_month if sell_on
  end

  def rental_income?
    rent_enabled.nil? ? usage == "rental" : rent_enabled == "1"
  end

  def schedule
    fields = attributes.symbolize_keys.slice(*RetirementPlan::PurchaseSchedule.members)
    RetirementPlan::PurchaseSchedule.new(**fields.merge(kind: asset_kind, assumptions: assumptions.compact_blank))
  end

  def asset_kind
    asset = RetirementPlan::AssetPreset.find(preset)
    asset && asset.owned_kind == "valuables" ? "other" : kind
  end

  def icon
    RetirementPlan::AssetPreset.find(preset)&.icon || (kind == "vehicle" ? "car-front" : "house")
  end

  def color
    RetirementPlan::Belonging::COLORS.fetch({ "home" => :property, "vehicle" => :vehicles, "other" => :other }.fetch(asset_kind))
  end

  def schedules(last_year)
    schedule.instances(last_year)
  end

  private
    def check_assumptions
      if preset.present?
        asset = RetirementPlan::AssetPreset.find(preset)
        errors.add(:preset, :invalid) unless asset && asset.defaults[:kind] == kind
      end
      if monthly_payment.present? && loan&.positive? && apr && term && errors.empty?
        errors.add(:monthly_payment, :invalid) unless schedule.payoff_months.between?(1, 600)
      end
      initial = market_value.presence&.to_d || price.to_d
      errors.add(:minimum, :invalid) if minimum.to_d > initial
      errors.add(:maximum, :invalid) if maximum.present? && maximum.to_d < initial
      errors.add(:repeat_until, :invalid) if repeat_until.present? && sell_on && repeat_until.to_i < sell_on.year
    end

    def future_purchase
      errors.add(:buy_on, :invalid) if buy_on && buy_on <= Date.current.beginning_of_month
    end
end
