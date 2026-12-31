# frozen_string_literal: true

# How one year of a plan comes to its tax: who it goes to, its rates, and how
# far the income fills the federal brackets. The figures are a
# RetirementPlan::TaxYear.
class RetirementPlans::TaxYearComponent < ViewComponent::Base
  # A set of brackets, filled from `starts`: gains sit on top of other income,
  # which takes its part of theirs. `room` is what is left in the last one used,
  # nil for none.
  Brackets = Data.define(:name, :bands, :starts, :room, :rate) do
    # What a bracket has space for; nil for the highest, which has no end.
    def size_of(band)
      band.upto - [ band.from, starts ].max if band.upto
    end

    # How much of that is full, in percent.
    def filled_share(band)
      band.upto ? band.amount / size_of(band) * 100 : 100
    end
  end

  attr_reader :plan, :simulation, :tax_year, :as_of

  def initialize(plan:, simulation:, tax_year:, as_of:)
    @plan = plan
    @simulation = simulation
    @tax_year = tax_year
    @as_of = as_of
  end

  def title
    t("retirement_plans.planner.milestones.in_year", year: tax_year.year, age: tax_year.age)
  end

  # The path to a year beside this one; nil past either end of the plan.
  def path_to(other)
    helpers.tax_year_retirement_plan_path(year: other, plan_id: plan.id, as_of: as_of.iso8601) if simulation.whole_years.cover?(other)
  end

  # Those with anything to pay, by name, and the total.
  def taxes
    names = { federal: t("retirement_plans.taxes.federal"), payroll: t("retirement_plans.taxes.payroll"), state: state_name, local: t("retirement_plans.taxes.local") }
    names.filter_map { |kind, name| [ name, tax_year.bill.public_send(kind) ] if tax_year.bill.public_send(kind).positive? } + [ [ t("retirement_plans.taxes.total"), tax_year.bill.total ] ]
  end

  def deduction
    tax_year.returns.sum(&:deduction)
  end

  # Of income and then of gains, for each return with some.
  def brackets
    names = tax_year.returns.one? ? [ %w[income gains] ] : [ %w[yours your_gains], %w[theirs their_gains] ]
    tax_year.returns.zip(names).flat_map do |filled, (income, gains)|
      [ (brackets_of(income, filled.income_bands, 0, filled.income) if filled.income.positive?), (brackets_of(gains, filled.gains_bands, filled.income, filled.income + filled.gains) if filled.gains.positive?) ]
    end.compact
  end

  def filled_text(set, band)
    return t("retirement_plans.tax_years.filled_open", amount: money(band.amount)) if band.upto.nil?

    t("retirement_plans.tax_years.filled", amount: money(band.amount), size: money(set.size_of(band)))
  end

  def money(amount)
    Money.new(amount.round, plan.user.family.currency).format(precision: 0)
  end

  def rate(share)
    helpers.number_to_percentage(share * 100, precision: 1, strip_insignificant_zeros: true)
  end

  private
    def brackets_of(name, bands, starts, reaches)
      used = bands.select { |band| band.amount.positive? }
      last = used.last
      room = last.upto - reaches if last.upto
      Brackets.new(name: t("retirement_plans.tax_years.bands.#{name}"), bands: used, starts: starts, room: (room if room&.>=(1)), rate: rate(last.rate / 100.0))
    end

    def state_name
      return t("retirement_plans.taxes.state") unless tax_year.state

      t("retirement_plans.taxes.state_of", state: RetirementPlan::Taxes::Tables.state_name(tax_year.state))
    end
end
