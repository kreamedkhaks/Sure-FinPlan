# When a tax strategy, and each part of it, starts and stops: at an age, or with
# a milestone or retirement wherever that moves. `strategy_anchors` holds what
# an end follows, by the end's name, in place of its age.
#
# A strategy counts in whole years. One that starts with a milestone starts in
# the first whole year from it, and one that stops with it goes on through the
# year before that, so that two can hand over to each other.
module RetirementPlan::StrategyWindows
  extend ActiveSupport::Concern

  PREFIXES = %w[strategy conversions shields harvests].freeze
  # The two ends of each.
  ENDS = PREFIXES.to_h { |prefix| [ prefix, [ "#{prefix}_from", "#{prefix}_until" ] ] }.freeze
  # What a form sends for them.
  FIELDS = ENDS.values.flatten.flat_map { |name| [ "#{name}_anchor", "#{name}_year" ] }.freeze

  # The first year of something that starts with a milestone. One behind
  # already starts it this year.
  def self.first_year(moment)
    moment.reached_already ? moment.year : moment.next_year
  end

  included do
    ENDS.values.flatten.each do |name|
      define_method(:"#{name}_anchor") { strategy_anchors[name] }

      define_method(:"#{name}_anchor=") do |value|
        self.strategy_anchors = strategy_anchors.except(name).merge({ name => value.presence }.compact)
      end

      # The year of its age.
      define_method(:"#{name}_year") { birth_year + self["#{name}_age"] if birth_year && self["#{name}_age"] }

      define_method(:"#{name}_year=") do |value|
        self["#{name}_age"] = (value.to_i - birth_year if value.present? && birth_year)
      end
    end

    before_validation { strategy_anchors.each_key { |name| self["#{name}_age"] = nil } }
    validate :strategy_follows_its_own_milestones, if: :strategy_anchors_changed?
    validate :strategy_stops_after_it_starts, if: :strategy_anchors_changed?
  end

  # The names of the ends that follow a milestone.
  def strategy_ends_at(milestone_id)
    strategy_anchors.select { |_, anchor| anchor == milestone_id }.keys
  end

  # The same settings with ages where they follow any of these, from `moments`
  # (RetirementPlan::Simulation#moments). What waits for one that is never
  # reached goes by nothing any more.
  def strategy_without_anchors(milestone_ids, moments)
    let_go = strategy_anchors.select { |_, anchor| anchor.in?(milestone_ids) }
    ages = let_go.to_h do |name, anchor|
      first = moments[anchor]&.then { |moment| RetirementPlan::StrategyWindows.first_year(moment) }
      [ "#{name}_age", (first - birth_year - (name.end_with?("_until") ? 1 : 0) if first) ]
    end
    { **ages, "strategy_anchors" => strategy_anchors.except(*let_go.keys) }
  end

  # The strategy of the plan a What If is of, following the What If's own copies
  # of its milestones. One it no longer has gives the age it had.
  def saved_strategy_settings(as_of:)
    own = copies_of_milestones
    gone = baseline.strategy_anchors.values - own.keys - [ RetirementPlan::Timeline::RETIREMENT ]
    settings = baseline.strategy_settings
    settings = settings.merge(baseline.strategy_without_anchors(gone, baseline.milestone_moments(as_of: as_of))) if gone.any?
    settings.merge("strategy_anchors" => settings["strategy_anchors"].transform_values { |anchor| own.fetch(anchor, anchor) })
  end

  # A form's settings, made on the plan this What If is of, as this one's own. A
  # milestone it doesn't have yet, as one added to the plan since, comes with them.
  def strategy_from_baseline(attributes)
    followed = attributes.to_h.filter_map { |name, value| value if name.to_s.end_with?("_anchor") }
    baseline.copy_missing_milestones(followed, to: self)
    own = copies_of_milestones
    attributes.to_h.to_h { |name, value| [ name, name.to_s.end_with?("_anchor") ? own.fetch(value, value) : value ] }
  end

  # The ids of its milestones by those they were copied from.
  def copies_of_milestones
    custom_milestones.reorder(nil).where.not(copied_from_id: nil).pluck(:copied_from_id, :id).to_h
  end

  private
    # As RetirementPlan::TaxStrategy takes them: for each window, what its start
    # and its end follow.
    def strategy_links(settings)
      { years: "strategy", converting: "conversions", shielding: "shields", harvesting: "harvests" }
        .transform_values { |prefix| settings["strategy_anchors"].values_at(*ENDS.fetch(prefix)) }.select { |_, links| links.any? }
    end

    def strategy_follows_its_own_milestones
      known = [ RetirementPlan::Timeline::RETIREMENT, *custom_milestones.reorder(nil).pluck(:id) ]
      strategy_anchors.each { |name, anchor| errors.add(:"#{name}_age", :not_in_plan) unless anchor.in?(known) }
    end

    def strategy_stops_after_it_starts
      ENDS.each_value do |from, to|
        errors.add(:"#{to}_age", :same_milestone) if strategy_anchors[from] && strategy_anchors[from] == strategy_anchors[to]
      end
    end
end
