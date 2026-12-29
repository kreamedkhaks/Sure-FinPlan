# frozen_string_literal: true

# The plan's markers as a list, in the order they come: behind the user first,
# then by year, then those the plan never reaches.
class RetirementPlans::MilestonesComponent < ViewComponent::Base
  PILL_TONES = { planning: :indigo, success: :success, warning: :warning, neutral: :neutral }.freeze

  renders_one :notes

  def initialize(markers:, as_of:, retirement_on: nil)
    @markers = markers
    @as_of = as_of
    @retirement_on = retirement_on
  end

  def markers
    @markers.sort_by.with_index { |marker, i| [ marker.reached_already ? 0 : (marker.year || Float::INFINITY), i ] }
  end

  def attributes(marker)
    return { marker: marker.key } unless marker.kind == :milestone

    { milestone: marker.key, milestone_reached: (true if marker.reached_already), milestone_year: marker.year }.compact
  end

  def detail(marker)
    if marker.reached_already
      t("retirement_plans.planner.milestones.already_there")
    elsif marker.year.nil?
      t("retirement_plans.planner.milestones.not_reached")
    else
      date = marker.kind == :retirement && @retirement_on ? I18n.l(@retirement_on, format: :month_year) : marker.year
      t("retirement_plans.planner.milestones.in_year", year: date, age: marker.age)
    end
  end

  def status(marker)
    if marker.reached_already
      t("retirement_plans.planner.milestones.reached")
    elsif marker.year.nil?
      t("retirement_plans.planner.milestones.out_of_reach")
    elsif marker.year <= @as_of.year
      t("retirement_plans.planner.milestones.this_year")
    else
      t("retirement_plans.planner.milestones.in_years", count: marker.year - @as_of.year)
    end
  end

  def status_tone(marker)
    marker.reached_already ? :success : PILL_TONES.fetch(marker.tone)
  end

  def ring_label(marker)
    t("retirement_plans.summary.progress", percent: marker.progress) if marker.progress
  end
end
