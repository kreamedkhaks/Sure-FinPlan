class Import::AccountTypeMapping < Import::Mapping
  validates :value, presence: true
  validate :value_is_a_complete_type, if: -> { value.present? }

  # Import#sync_mappings saves without validating, so this can't be a
  # before_validation.
  before_create :suggest_investment_type, if: -> { value.blank? }

  class << self
    def mappables_by_key(import)
      import.rows.map(&:entity_type).uniq.index_with { nil }
    end
  end

  def selectable_values
    Import::AccountTypeChoice.options(currency: import.family.currency)
  end

  def requires_selection?
    true
  end

  def values_count
    import.rows.where(entity_type: key).count
  end

  def create_mappable!
    # no-op
  end

  def choice
    Import::AccountTypeChoice.parse(value)
  end

  private
    # "401(k)" in the file's type column already says which type to create.
    def suggest_investment_type
      suggestion = Import::AccountTypeChoice.suggest(type: "Investment", name: key)
      self.value = suggestion.to_s if suggestion.complete?
    end

    def value_is_a_complete_type
      errors.add(:value, :inclusion) unless choice.complete?
    end
end
