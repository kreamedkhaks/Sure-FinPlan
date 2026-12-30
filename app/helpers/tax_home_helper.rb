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

  # What kind of place has a tax there, and what is counted until one is chosen.
  def tax_place_note(code)
    rules = RetirementPlan::Taxes::Tables.local(code)
    key = rules[:everywhere] ? "everywhere" : rules[:kind]
    t("planning.tax_home.notes.#{key}", state: RetirementPlan::Taxes::Tables.state_name(code), kind: t("planning.tax_home.kinds.#{rules[:kind]}"),
      rate: number_to_percentage(rules[:typical] || 0, precision: 2, strip_insignificant_zeros: true))
  end
end
