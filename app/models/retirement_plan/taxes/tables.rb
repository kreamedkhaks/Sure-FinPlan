# The U.S. tax tables: federal and state income tax, what states make of money
# in retirement, and city and county taxes.
module RetirementPlan::Taxes::Tables
  INCOME = Rails.application.config_for(:us_income_tax)
  RETIREMENT = Rails.application.config_for(:us_state_retirement_tax)
  LOCAL = Rails.application.config_for(:us_local_tax)

  FEDERAL = INCOME[:federal]
  FEDERAL_YEAR = FEDERAL[:year]
  ESTATE_EXEMPTION = FEDERAL[:estate][:exemption]
  ESTATE_RATE = BigDecimal(FEDERAL[:estate][:rate]) / 100
  STATES_YEAR = INCOME[:states_year]
  # A place that is not in the tables, whose rate the user enters.
  ELSEWHERE = "elsewhere"

  # A state's income tax from a year on: its brackets, in the money of `year`,
  # its deduction and credit with what each person of 65 or over adds to them,
  # which of these its law raises with inflation, whether the highest bracket
  # is left out of that, the income the credit ends above, and what it takes off
  # for federal tax.
  StateTable = Data.define(:from, :year, :brackets, :deduction, :aged, :credit, :aged_credit, :indexed, :top_fixed, :credit_upto, :federal_tax)

  module_function

  # A StateTable for each year the state's brackets change, in order; none where
  # income isn't taxed.
  def state_tables(code, filing)
    state = INCOME[:states][code]
    table = state && state[filing] or return []

    [ { from: STATES_YEAR, year: state[:year] }, *state[:changes] ].map do |change|
      StateTable.new(from: change[:from], year: change[:year] || change[:from], brackets: change.dig(filing, :brackets) || table[:brackets],
                     indexed: state[:indexed] || [], top_fixed: state[:top_fixed] || false,
                     credit_upto: state[:credit_upto], federal_tax: state[:federal_tax],
                     **%i[deduction aged credit aged_credit].index_with { |part| table[part] || 0 })
    end
  end

  def states
    INCOME[:states].map { |code, state| [ state[:name], code.to_s ] }
  end

  def state?(code)
    code.present? && INCOME[:states].key?(code.to_sym)
  end

  def state_name(code)
    INCOME[:states].dig(code.to_sym, :name) if state?(code)
  end

  def local(state)
    LOCAL[state.to_sym] if state.present?
  end

  # States where a city, county or school district can tax what residents earn.
  def local_states
    LOCAL.keys.map(&:to_s)
  end

  # Every place by the key a plan keeps it under, which has its state in it, as
  # different states have places of the same name.
  def places(state)
    local(state)[:places].keys.map { |name| [ name.to_s, "#{state}/#{name}" ] }
  end

  def place?(state, key)
    return false if key.blank? || local(state).nil?

    from, name = key.split("/", 2)
    from == state && (name == ELSEWHERE || local(state)[:places].key?(name.to_s.to_sym))
  end

  def elsewhere?(key)
    key.to_s.end_with?("/#{ELSEWHERE}")
  end

  # What a place charges, each as `base` and its `rate`, `brackets` or a
  # `yearly` amount; nil where nothing local applies. With no place chosen, a
  # state where every place has a tax counts its typical rate.
  def local_rule(state, key, rate: nil, joint: false)
    rules = local(state) or return
    return ({ base: rules[:base], rate: rules[:typical], exemption: 0 } if rules[:everywhere]) unless place?(state, key)

    place = elsewhere?(key) ? rate.to_f * 100 : rules[:places][key.split("/", 2).last.to_sym]
    place = { rate: place } unless place.is_a?(Hash)
    { base: rules[:base], rate: place[:rate], brackets: place[joint ? :joint : :single], yearly: place[:yearly], exemption: rules[:exemption] || 0 }
      .merge(place.slice(:base))
  end
end
