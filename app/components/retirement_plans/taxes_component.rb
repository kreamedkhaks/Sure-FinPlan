# The tax a plan pays in its first whole year of work and its first whole year
# of retirement, by who it goes to.
class RetirementPlans::TaxesComponent < ApplicationComponent
  KINDS = %i[federal payroll state local].freeze
  Row = Data.define(:key, :name, :amounts)

  attr_reader :plan, :simulation

  def initialize(plan:, simulation:)
    @plan = plan
    @simulation = simulation
  end

  # Each year with whether it is a retired one.
  def years
    @years ||= begin
      whole = simulation.whole_years.to_a
      retired = whole.find { |year| simulation.retired_in?(year) }
      working = whole.first unless whole.first == retired
      { working => false, retired => true }.compact.reject { |year, _| year.nil? }
    end
  end

  def rows
    bills = years.keys.index_with { |year| simulation.taxes_in(year) }
    [ *KINDS, :total ].map { |kind| Row.new(key: kind, name: name_of(kind), amounts: bills.transform_values { |bill| bill.public_send(kind) }) }
  end

  def year_label(year, retired)
    t("retirement_plans.taxes.#{retired ? "retired" : "working"}", year: year)
  end

  def money(amount)
    Money.new(amount, plan.user.family.currency).format(precision: 0)
  end

  # What stands between the plan and local tax: no state, or a state that has
  # some and no place chosen, or a place with no rate given.
  def missing
    return t("retirement_plans.taxes.no_state") if plan.tax_state.nil?

    helpers.tax_place_note(plan.tax_state) if tables.local(plan.tax_state) && (plan.tax_place.nil? || unrated?)
  end

  def assumptions
    t("retirement_plans.taxes.assumptions", federal: tables::FEDERAL_YEAR, states: tables::STATES_YEAR)
  end

  private
    def tables
      RetirementPlan::Taxes::Tables
    end

    def unrated?
      tables.elsewhere?(plan.tax_place) && plan.tax_local_rate.nil?
    end

    def name_of(kind)
      case kind
      when :state then state ? t("retirement_plans.taxes.state_of", state: tables.state_name(state)) : t("retirement_plans.taxes.state")
      when :local then place && state == plan.tax_state ? t("retirement_plans.taxes.local_of", place: place) : t("retirement_plans.taxes.local")
      else t("retirement_plans.taxes.#{kind}")
      end
    end

    # The one that taxes both years; nil when a move comes between them.
    def state
      states = years.keys.map { |year| simulation.tax_state_in(year) }.uniq
      states.first.to_s.presence if states.one?
    end

    def place
      plan.tax_place.split("/", 2).last if plan.tax_place && !tables.elsewhere?(plan.tax_place)
    end
end
