class RetirementPlan::Purchase < ApplicationRecord
  include RetirementPlan::Anchored

  belongs_to :retirement_plan, touch: true

  # In place of a date, what each happens with: a milestone or retirement.
  anchors :buy, milestone: :buy_milestone, retirement: :buy_at_retirement
  anchors :sell, milestone: :sell_milestone, retirement: :sell_at_retirement
  anchors :repeat_until, milestone: :repeat_until_milestone, retirement: :repeat_until_at_retirement
  DATES = %w[buy_on buy_milestone_id buy_at_retirement sell_on sell_milestone_id sell_at_retirement].freeze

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
  validates :sell_on, presence: true, if: -> { sell_anchor.nil? && (repeat_gap.present? || broker_fee.to_d.positive?) }
  validate :check_assumptions

  validates :name, presence: true, length: { maximum: 80 }
  validates :kind, inclusion: { in: %w[home vehicle] }
  validates :buy_on, presence: true, unless: :buy_anchor
  validates :sell_on, comparison: { greater_than: :buy_on }, if: -> { buy_on && sell_on }
  validates :price, numericality: { greater_than: 0 }
  validates :price, :loan, :closing_cost, :annual_cost, :selling_cost, numericality: { less_than: 10**16 }
  validates :loan, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: :price }, if: :price
  validates :closing_cost, :annual_cost, :selling_cost, numericality: { greater_than_or_equal_to: 0 }
  validates :term, numericality: { only_integer: true, in: 1..50 }
  validates :apr, numericality: { in: 0..100 }
  validates :growth, numericality: { in: -100..100 }
  validates :sell_on, presence: true, if: -> { sell_anchor.nil? && (selling_cost&.positive? || sell_on_before_type_cast.present?) }
  validate :future_purchase, if: :will_save_change_to_buy_on?
  validate :milestones_are_the_plans
  # Only as the dates are chosen: a milestone can move past the other one later.
  validate :sold_after_it_is_bought, on: %i[create update], if: -> { (buy_anchor || sell_anchor) && changed.intersect?(DATES) }

  before_validation do
    self.repeat_until_anchor = nil if repeat_gap.blank?
    self.buy_on = buy_anchor ? nil : buy_on&.beginning_of_month
    self.sell_on = nil if sell_anchor
    self.sell_on = sell_on.beginning_of_month if sell_on
    self.repeat_until = nil if repeat_until_anchor
  end

  def rental_income?
    rent_enabled.nil? ? usage == "rental" : rent_enabled == "1"
  end

  def schedule
    fields = attributes.symbolize_keys.slice(*RetirementPlan::PurchaseSchedule.members)
    RetirementPlan::PurchaseSchedule.new(**fields.merge(kind: asset_kind, assumptions: assumptions.compact_blank,
      buy_link: buy_anchor, sell_link: sell_anchor, end_link: repeat_until_anchor))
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

  # Takes the dates a milestone about to go gives it, from `moments`
  # (RetirementPlan::Simulation#moments), so the plan stays as it is.
  def let_go!(milestone_id, moments)
    earliest = RetirementPlan::PurchaseSchedule.earliest(Date.current)
    bought, sold = schedule.dates(moments, earliest: earliest)
    dated = milestone_id.in?([ buy_milestone_id, sell_milestone_id ])
    last = moments[milestone_id]&.year if repeat_until_milestone_id == milestone_id

    assign_attributes(buy_anchor: nil, buy_on: bought) if buy_milestone_id == milestone_id
    assign_attributes(sell_anchor: nil, sell_on: sold) if sell_milestone_id == milestone_id
    assign_attributes(repeat_until_anchor: nil, repeat_until: last) if repeat_until_milestone_id == milestone_id
    self.sell_on = nil if dated && bought && sell_on && sell_on <= bought
    never_sell if sell_on.nil? && sell_anchor.nil?
    never_repeat if last && sell_on && last < sell_on.year
    save!(context: :letting_go)
  end

  private
    def never_sell
      self.selling_cost = 0
      self.broker_fee = nil
      never_repeat
    end

    def never_repeat
      assign_attributes(repeat_gap: nil, repeat_scale: nil, repeat_until: nil, repeat_until_anchor: nil)
    end

    def milestones_are_the_plans
      { buy_on: buy_milestone_id, sell_on: sell_milestone_id, repeat_until: repeat_until_milestone_id }.compact.each do |date, id|
        errors.add(date, :not_in_plan) unless retirement_plan&.custom_milestones&.exists?(id: id)
      end
    end

    # On the plan as it is saved, without this purchase's changes.
    def sold_after_it_is_bought
      return if errors.any?

      moments = RetirementPlan.find(retirement_plan_id).milestone_moments(as_of: Date.current)
      bought, sold = schedule.dates(moments, earliest: RetirementPlan::PurchaseSchedule.earliest(Date.current))
      errors.add(:sell_on, :not_after) if (buy_anchor && buy_anchor == sell_anchor) || (bought && sold && sold <= bought)
    end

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
