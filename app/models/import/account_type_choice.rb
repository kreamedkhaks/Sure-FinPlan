# The type of account to create for something in an imported file, kept as one
# string so it fits a single select: the type's name, and for an investment its
# subtype after a colon, such as "Investment:401k".
Import::AccountTypeChoice = Data.define(:type, :subtype) do
  class << self
    def parse(value)
      type, subtype = value.to_s.split(":", 2)
      new(type: type, subtype: subtype.presence)
    end

    # The choice for an account of this type and name, with an investment's
    # subtype left out when the name doesn't say.
    def suggest(type:, name:)
      new(type: type, subtype: type == "Investment" ? Investment.suggested_subtype(name) : nil)
    end

    # Grouped options for a select. Plain "Investment" is not one of them.
    def options(currency:)
      others = (Accountable::TYPES - [ "Investment" ]).map { |type| [ type.constantize.singular_display_name, type ] }
      investments = Investment.subtypes_grouped_for_select(currency: currency).map do |region, subtypes|
        label = I18n.t("import.account_types.investment_group", type: Investment.singular_display_name, region: region)
        [ label, subtypes.map { |name, subtype| [ name, new(type: "Investment", subtype: subtype).to_s ] } ]
      end

      [ [ I18n.t("import.account_types.accounts_group"), others ], *investments ]
    end
  end

  def accountable_class
    Accountable.from_type(type)
  end

  def complete?
    return Investment::SUBTYPES.key?(subtype) if type == "Investment"

    accountable_class.present?
  end

  def build_accountable
    subtype ? accountable_class.new(subtype: subtype) : accountable_class.new
  end

  def to_s
    [ type, subtype ].compact.join(":")
  end
end
