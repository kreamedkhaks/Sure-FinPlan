# Percentages in the editor, fractions in the calculation. Each calendar year
# uses the allocation at the age the plan owner turns that year.
class RetirementPlan::GlidePath
  DEFAULTS = {
    "enabled" => "0", "stock_growth" => "5.5", "dividend" => "1.5", "bond_growth" => "0", "yield_rate" => "4", "cash_rate" => "2",
    "start_age" => "35", "start_stocks" => "80", "start_bonds" => "15",
    "middle_age" => "", "middle_stocks" => "", "middle_bonds" => "",
    "end_age" => "65", "end_stocks" => "50", "end_bonds" => "40"
  }.freeze
  FIELDS = DEFAULTS.keys.freeze
  POINTS = %w[start middle end].freeze
  RATES = %w[stock_growth dividend bond_growth yield_rate cash_rate].freeze
  Mix = Data.define(:stocks, :bonds, :cash, :growth, :interest, :dividend)

  attr_reader :settings, :birth_year, :step

  def initialize(settings, birth_year:, step: 0)
    @settings = DEFAULTS.merge(settings.stringify_keys.slice(*FIELDS).transform_values(&:to_s))
    @birth_year = birth_year
    @step = step
    @years = {}
  end

  def enabled?
    settings["enabled"] == "1"
  end

  def valid?
    return false unless settings["enabled"].in?(%w[0 1])
    return false unless RATES.all? { |key| percent?(key, minimum: key.end_with?("_growth") ? -99 : 0) }
    return false if percent("stock_growth") + percent("dividend") > 1 || percent("bond_growth") + percent("yield_rate") > 1

    points.all? do |key|
      age = settings["#{key}_age"]
      age.match?(/\A\d{1,3}\z/) && age.to_i <= 120 &&
        percent?("#{key}_stocks") && percent?("#{key}_bonds") &&
        percent("#{key}_stocks") + percent("#{key}_bonds") <= 1
    end && anchors.each_cons(2).all? { |a, b| a.first < b.first }
  end

  def in_year(year)
    @years[year] ||= begin
      age = (year - birth_year).clamp(anchors.first.first, anchors.last.first)
      left, right = anchors.each_cons(2).find { |a, b| age.between?(a.first, b.first) }
      share = (age - left.first).to_d.div(right.first - left.first, 18)
      stocks = left[1] + (right[1] - left[1]) * share
      bonds = left[2] + (right[2] - left[2]) * share
      cash = 1 - stocks - bonds
      dividend = stocks * percent("dividend")
      interest = bonds * percent("yield_rate") + cash * percent("cash_rate")
      total = stocks * percent("stock_growth") + bonds * percent("bond_growth") + dividend + interest
      Mix.new(stocks:, bonds:, cash:, growth: [ total + step, -1 ].max, interest:, dividend:)
    end
  end

  def shifted(change)
    self.class.new(settings, birth_year: birth_year, step: step + change)
  end

  # The cache key must not depend on which years were already evaluated.
  def as_json(*)
    [ settings, birth_year, step ]
  end

  private
    def points
      settings.values_at("middle_age", "middle_stocks", "middle_bonds").all?(&:blank?) ? %w[start end] : POINTS
    end

    def anchors
      @anchors ||= points.map { |key| [ settings["#{key}_age"].to_i, percent("#{key}_stocks"), percent("#{key}_bonds") ] }
    end

    def percent?(key, minimum: 0)
      settings[key].match?(/\A-?(?:\d{1,3}(?:\.\d{1,4})?|\.\d{1,4})\z/) && settings[key].to_d.between?(minimum, 100)
    end

    def percent(key)
      settings.fetch(key).to_d / 100
    end
end
