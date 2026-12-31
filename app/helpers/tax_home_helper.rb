module TaxHomeHelper
  # Every state's places in one list, each marked with its state so the browser
  # can keep those of the one chosen.
  def tax_place_options(selected)
    tables = RetirementPlan::Taxes::Tables
    options = tables.local_states.flat_map do |code|
      [ *tables.places(code), [ t("planning.tax_home.elsewhere"), "#{code}/#{tables::ELSEWHERE}" ] ].map { |name, key| [ name, key, { data: { state: code } } ] }
    end
    options_for_select(options, selected)
  end

  # Where a plan or a milestone that moves it has the household taxed: "Columbus,
  # Ohio". Nil without a state.
  def tax_home_name(home)
    tables = RetirementPlan::Taxes::Tables
    return if home.tax_state.blank?

    place = home.tax_place&.split("/", 2)&.last
    [ (tables.elsewhere?(home.tax_place) ? t("planning.tax_home.elsewhere") : place), tables.state_name(home.tax_state) ].compact.join(", ")
  end

  # What kind of place has a tax there, and what is counted until one is chosen.
  def tax_place_note(code)
    rules = RetirementPlan::Taxes::Tables.local(code)
    key = rules[:everywhere] ? "everywhere" : rules[:kind]
    t("planning.tax_home.notes.#{key}", state: RetirementPlan::Taxes::Tables.state_name(code), kind: t("planning.tax_home.kinds.#{rules[:kind]}"),
      rate: number_to_percentage(rules[:typical] || 0, precision: 2, strip_insignificant_zeros: true))
  end
end
