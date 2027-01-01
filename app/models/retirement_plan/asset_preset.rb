class RetirementPlan::AssetPreset < Data.define(:key, :group, :icon, :owned_kind)
  GROUPS = {
    property: { house: "house", rental: "house-plus", commercial: "building-2", land: "trees", building: "building" },
    vehicles: { car: "car-front", motorcycle: "bike", boat: "ship" },
    valuables: { jewelry: "gem", metals: "coins", instrument: "guitar", art: "palette" },
    other: { furniture: "sofa", machinery: "tractor", custom: "package" }
  }.freeze

  def self.all
    @all ||= GROUPS.flat_map do |group, types|
      types.map do |key, icon|
        kind = case group
        when :property then key == :house ? "home" : "property"
        when :vehicles then "vehicle"
        else "valuables"
        end
        new(key: key.to_s, group: group, icon: icon, owned_kind: kind)
      end
    end.freeze
  end

  def self.find(key)
    all.find { |item| item.key == key }
  end

  def name
    I18n.t("planning.real_assets.types.#{key}")
  end

  # Its name says what it is for.
  def hint
  end

  def color
    RetirementPlan::Belonging::COLORS.fetch(group == :valuables ? :other : group)
  end

  def defaults
    vehicle = group == :vehicles
    defaults = { name: name, kind: vehicle ? "vehicle" : "home", preset: key,
      usage: %w[rental commercial].include?(key) ? "rental" : "personal",
      growth: vehicle ? -15 : (group == :property ? 3 : 0), term: vehicle ? 5 : 30 }
    return defaults unless key == "house"

    defaults.merge(growth: 3.9, property_tax: 1.45, insurance: 0.43, maintenance: 1)
  end
end
