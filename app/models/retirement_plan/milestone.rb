# A moment in a plan its user names, such as buying a home or reaching an
# amount. RetirementPlan::Timeline works out when its criteria are met; the
# plan's streams can start or end with it, and its purchases and sales
# happen with it.
class RetirementPlan::Milestone < ApplicationRecord
  include RetirementPlan::TaxHome

  # What each type starts with. They differ in nothing else.
  DEBT_FREE = { subject: "metric", metric: "debt", operator: "falls_to", target: "today", amount: 0 }.freeze
  SPENDING_MULTIPLE = { subject: "metric", metric: "savings", operator: "reaches", target: "multiple" }.freeze
  PRESETS = {
    "custom" => { icon: "flag" },
    "home" => { icon: "house" },
    "move" => { icon: "truck" },
    "new_job" => { icon: "briefcase" },
    "sabbatical" => { icon: "plane" },
    "marriage" => { icon: "heart" },
    "kid" => { icon: "baby" },
    "school" => { icon: "book-open" },
    "graduation" => { icon: "graduation-cap" },
    "gap_year" => { icon: "map" },
    "debt_free" => { icon: "circle-check", criterion: DEBT_FREE },
    "lean_fire" => { icon: "flame", criterion: SPENDING_MULTIPLE.merge(amount: 15) },
    "fire" => { icon: "flame", criterion: SPENDING_MULTIPLE.merge(amount: 25) },
    "chubby_fire" => { icon: "flame", criterion: SPENDING_MULTIPLE.merge(amount: 37) },
    "fat_fire" => { icon: "flame", criterion: SPENDING_MULTIPLE.merge(amount: 50) }
  }.freeze
  # The type that can say where the household pays tax from then on.
  MOVE = "move".freeze
  NAME_LIMIT = 60
  NOTES_LIMIT = 2_000
  ICONS = (PRESETS.values.pluck(:icon) + %w[car dog landmark gift piggy-bank star sun trees umbrella trophy stethoscope ship]).uniq.freeze

  belongs_to :retirement_plan
  has_many :criteria, -> { order(:position) }, class_name: "RetirementPlan::MilestoneCriterion", inverse_of: :milestone, dependent: :destroy
  accepts_nested_attributes_for :criteria, allow_destroy: true

  before_validation :number_criteria

  normalizes :name, with: ->(name) { name.strip }
  validates :name, presence: true, length: { maximum: NAME_LIMIT }
  validates :preset, inclusion: { in: PRESETS.keys }
  validates :icon, inclusion: { in: ICONS }, allow_nil: true
  validates :notes, length: { maximum: NOTES_LIMIT }
  validate :has_criteria
  validate :keeps_its_date_for_years_ahead, on: :update

  scope :in_order, -> { order(:created_at, :id) }

  # A new milestone of a type, filled in but not saved.
  def self.from_preset(plan, preset, year:)
    preset = "custom" unless PRESETS.key?(preset)
    milestone = new(retirement_plan: plan, preset: preset, name: (I18n.t("retirement_plans.milestones.presets.#{preset}") unless preset == "custom"))
    milestone.criteria.build(PRESETS.dig(preset, :criterion) || { subject: "year", operator: "in", year: year })
    milestone
  end

  # Its own icon, or its type's.
  def icon
    super.presence || PRESETS.dig(preset, :icon)
  end

  def to_timeline
    RetirementPlan::Timeline::Milestone.new(id: id, criteria: kept_criteria.map(&:to_timeline))
  end

  # Whether it changes where the plan pays state and local tax.
  def moves?
    preset == MOVE && tax_state.present?
  end

  def starting_streams
    retirement_plan.streams.where(start_milestone_id: id)
  end

  def ending_streams
    retirement_plan.streams.where(end_milestone_id: id)
  end

  # The income whose part-time years start or end with it.
  def slowing_streams
    retirement_plan.streams.where(part_time_from_milestone_id: id)
  end

  def resuming_streams
    retirement_plan.streams.where(part_time_to_milestone_id: id)
  end

  def buying_purchases
    retirement_plan.purchases.where(buy_milestone_id: id)
  end

  def selling_purchases
    retirement_plan.purchases.where(sell_milestone_id: id)
  end

  # Those bought again until it.
  def replacing_purchases
    retirement_plan.purchases.where(repeat_until_milestone_id: id)
  end

  # Criteria of the plan's other milestones that follow this one.
  def followers
    RetirementPlan::MilestoneCriterion.where(other_milestone_id: id)
  end

  # What of the tax strategy starts, or stops, with it.
  def starting_strategies
    strategies("_from")
  end

  def ending_strategies
    strategies("_until")
  end

  # The same criteria under the same name. What is tied to this one stays with
  # it.
  def duplicate!
    copy = retirement_plan.custom_milestones.new(attributes.except("id", "retirement_plan_id", "copied_from_id", "created_at", "updated_at"))
    criteria.each { |criterion| copy.criteria.build(criterion.attributes.except("id", "milestone_id", "created_at", "updated_at")) }
    copy.save!
    copy
  end

  # Deletes the milestone, giving everything tied to it the month it had, from
  # `moments` (RetirementPlan::Simulation#moments). False, with nothing
  # changed, when something waits for a milestone that is never reached:
  # without the link it would start now.
  def remove(moments)
    moment = moments[id]
    waiting = moment ? [] : (starting_streams.pluck(:name) + slowing_streams.pluck(:name) + buying_purchases.pluck(:name) + starting_strategies + followers.includes(:milestone).map { |criterion| criterion.milestone.name }).uniq
    if waiting.any?
      errors.add(:base, :waited_for, names: waiting.to_sentence)
      return false
    end

    transaction do
      starting_streams.each { |stream| stream.update!(start_anchor: nil, **RetirementPlan::Timeline.edge_of(:start, RetirementPlan::Timeline.start_of(stream.start_link, moments))) }
      ending_streams.each { |stream| stream.update!(end_anchor: nil, **RetirementPlan::Timeline.edge_of(:end, RetirementPlan::Timeline.end_of(stream.end_link, moments))) }
      slowing_streams.each { |stream| stream.update!(part_time_from_anchor: nil, **first_part_time_month(moment)) }
      resuming_streams.each { |stream| stream.update!(part_time_to_anchor: nil, **last_part_time_month(moment)) }
      (buying_purchases + selling_purchases + replacing_purchases).uniq.each { |purchase| purchase.let_go!(id, moments) }
      retirement_plan.update!(retirement_plan.strategy_without_anchors([ id ], moments)) if retirement_plan.strategy_ends_at(id).any?
      followers.each { |criterion| criterion.settle!(moment) }
      reload.destroy!
    end
    true
  rescue ActiveRecord::RecordInvalid => error
    # Something that ends before it starts never ran, and no pair of years says so.
    errors.add(:base, :unsettled, name: error.record.is_a?(RetirementPlan) ? I18n.t("tax_strategies.windows.strategy") : error.record.try(:name) || name)
    false
  end

  # What starts, ends or follows with it, by name.
  def tied_names
    { starting: (starting_streams.pluck(:name) + slowing_streams.pluck(:name)).uniq + starting_strategies,
      ending: (ending_streams.pluck(:name) + resuming_streams.pluck(:name)).uniq + ending_strategies,
      buying: buying_purchases.pluck(:name), selling: selling_purchases.pluck(:name), replacing: replacing_purchases.pluck(:name), following: followers.includes(:milestone).map { |criterion| criterion.milestone.name }.uniq }
  end

  private
    def strategies(side)
      retirement_plan.strategy_ends_at(id).filter_map { |name| I18n.t("tax_strategies.windows.#{name.delete_suffix(side)}") if name.end_with?(side) }
    end

    def first_part_time_month(moment)
      first = RetirementPlan::Timeline.date_of(moment.from)
      { part_time_from: first[:year], part_time_from_month: first[:month] }
    end

    # The one before it, or the plan's last when it is never reached.
    def last_part_time_month(moment)
      return { part_time_to: retirement_plan.birth_year + retirement_plan.end_age } if moment.nil?

      last = RetirementPlan::Timeline.date_of(moment.from - 1)
      { part_time_to: last[:year], part_time_to_month: last[:month] }
    end

    # Something set some years ahead of this one needs its date known, so its
    # criteria cannot come to wait on money.
    def keeps_its_date_for_years_ahead
      return if kept_criteria.any?(&:invalid?)

      others = retirement_plan.custom_milestones.includes(:criteria).reject { |milestone| milestone.id == id }.map(&:to_timeline)
      own = RetirementPlan::Timeline::Milestone.new(id: id, criteria: kept_criteria.map(&:to_timeline))
      calendar = RetirementPlan::Timeline::Calendar.new(milestones: others + [ own ], retirement_year: nil, first_year: nil, last_year: nil)

      ahead = retirement_plan.streams.where(start_offset_years: ...0).pluck(:name, :start_milestone_id) +
        retirement_plan.streams.where(end_offset_years: ...0).pluck(:name, :end_milestone_id) +
        RetirementPlan::MilestoneCriterion.where(milestone_id: others.map(&:id), offset_years: ...0).includes(:milestone).map { |criterion| [ criterion.milestone.name, criterion.other_milestone_id ] }
      names = ahead.filter_map { |name, milestone_id| name if milestone_id && !calendar.dated?(milestone_id) }.uniq
      errors.add(:base, :years_ahead, names: names.to_sentence) if names.any?
    end

    def kept_criteria
      criteria.reject(&:marked_for_destruction?)
    end

    def number_criteria
      kept_criteria.each_with_index { |criterion, index| criterion.position = index }
    end

    def has_criteria
      errors.add(:base, :no_criteria) if kept_criteria.empty?
    end
end
