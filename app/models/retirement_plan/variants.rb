# A user's several plans: the main one, named ones beside it, and a What If
# draft of any of them. Each has its own settings, streams and funding
# accounts; balances and the date of birth are the user's, so every plan
# shares them.
module RetirementPlan::Variants
  extend ActiveSupport::Concern

  NAME_LIMIT = 60
  # What a copy does not take from its original.
  OWN_ATTRIBUTES = %w[id name main what_if_of_id created_at updated_at].freeze

  included do
    belongs_to :baseline, class_name: "RetirementPlan", foreign_key: :what_if_of_id, inverse_of: :what_if, optional: true
    has_one :what_if, class_name: "RetirementPlan", foreign_key: :what_if_of_id, inverse_of: :baseline, dependent: :destroy

    # The plans a user keeps, without the What If drafts.
    scope :kept, -> { where(what_if_of_id: nil) }
    scope :in_order, -> { order(main: :desc, created_at: :asc) }

    normalizes :name, with: ->(name) { name.strip.presence }
    validates :name, presence: true, unless: -> { main? || what_if? }
    validates :name, length: { maximum: NAME_LIMIT }, uniqueness: { scope: :user_id }, allow_nil: true

    after_update :share_birth, if: -> { (saved_change_to_birth_year? || saved_change_to_birth_month?) && !what_if? }
  end

  class_methods do
    # The user's main plan, or an unsaved one carrying the column defaults.
    # Never writes: opening a page must not create a row.
    def for(user)
      find_by(user: user, main: true) || new(user: user)
    end

    # The plan the user last chose to work on, or their main one.
    def selected_for(user)
      find_by(user: user, id: user.selected_retirement_plan_id) || self.for(user)
    end
  end

  def what_if?
    what_if_of_id.present?
  end

  # A new plan with this one's settings, milestones, streams and funding
  # accounts, its streams, purchases and milestones tied to its own copies.
  # Streams keep the date their amounts are valued on, and links to accounts
  # that cannot fund a plan right now come too, so rows are copied as stored.
  def copy!(**attributes)
    transaction do
      lock!
      copy = self.class.create!(self.attributes.except(*OWN_ATTRIBUTES).merge("main" => false, "strategy_anchors" => {}, **attributes.stringify_keys))
      ids = copy_milestones(custom_milestones.reload.ids, to: copy)
      copy.update!(strategy_anchors: strategy_anchors.transform_values { |anchor| ids.fetch(anchor, anchor) }) if strategy_anchors.any?
      lines = streams.reload.ids.index_with { SecureRandom.uuid }
      copy_rows(streams) do |row|
        { "id" => lines.fetch(row["id"]), "retirement_plan_id" => copy.id, "start_milestone_id" => ids[row["start_milestone_id"]], "end_milestone_id" => ids[row["end_milestone_id"]],
          "part_time_from_milestone_id" => ids[row["part_time_from_milestone_id"]], "part_time_to_milestone_id" => ids[row["part_time_to_milestone_id"]] }
      end
      copy_rows(RetirementPlan::Contribution.where(stream_id: lines.keys)) { |row| { "stream_id" => lines.fetch(row["stream_id"]) } }
      copy_rows(purchases) do |row|
        { "retirement_plan_id" => copy.id, **%w[buy_milestone_id sell_milestone_id repeat_until_milestone_id].index_with { |link| ids[row[link]] } }
      end
      copy_rows(funding_links) { { "retirement_plan_id" => copy.id } }
      copy_rows(account_settings) { { "retirement_plan_id" => copy.id } }
      copy
    end
  end

  # Those of these milestones, and of the ones they wait for in turn, that a copy
  # of this plan has no copy of.
  def copy_missing_milestones(milestone_ids, to:)
    known = to.copies_of_milestones
    missing, asked = [], milestone_ids
    while (asked = custom_milestones.reorder(nil).where(id: asked).ids - known.keys - missing).any?
      missing += asked
      asked = RetirementPlan::MilestoneCriterion.where(milestone_id: asked).where.not(other_milestone_id: nil).pluck(:other_milestone_id)
    end
    copy_milestones(missing, to: to, known: known)
  end

  # The draft of this plan, started as a copy of it. An open draft is
  # returned as it is, so its changes are not lost.
  def start_what_if!
    raise ArgumentError, "a What If cannot have a What If" if what_if?

    what_if || copy!(what_if_of_id: id)
  rescue ActiveRecord::RecordNotUnique
    reload_what_if
  end

  # Ends a draft by making its plan what the draft is. Returns the plan.
  def keep_what_if!
    raise ArgumentError, "not a What If" unless what_if?

    transaction do
      plan = self.class.lock.find(what_if_of_id)
      lock!
      plan.purchases.destroy_all
      plan.streams.destroy_all
      plan.funding_links.destroy_all
      plan.account_settings.destroy_all
      plan.send(:clear_milestone_criteria)
      plan.custom_milestones.destroy_all
      [ streams, purchases, funding_links, account_settings, custom_milestones.reorder(nil) ].each { |rows| rows.update_all(retirement_plan_id: plan.id) }
      # Its strategy can follow those milestones, so they are its own by now.
      plan.reload.update!(attributes.except(*OWN_ATTRIBUTES))
      self.class.find(id).destroy!
      plan
    end
  end

  # Ends a draft by keeping it as a plan of its own.
  def save_what_if_as(name)
    update(name: name, what_if_of_id: nil)
  end

  private
    # Their copies' ids by their own.
    def copy_milestones(milestone_ids, to:, known: {})
      ids = milestone_ids.index_with { SecureRandom.uuid }
      copy_rows(custom_milestones.reorder(nil).where(id: milestone_ids)) { |row| { "id" => ids.fetch(row["id"]), "retirement_plan_id" => to.id, "copied_from_id" => row["id"] } }
      copy_rows(RetirementPlan::MilestoneCriterion.where(milestone_id: milestone_ids)) do |row|
        { "milestone_id" => ids.fetch(row["milestone_id"]), "other_milestone_id" => known.merge(ids)[row["other_milestone_id"]] }
      end
      ids
    end

    # Rows as stored, with what the block says of each in place of its own.
    def copy_rows(rows)
      copied = rows.reload.map { |row| row.attributes.except("id", "created_at", "updated_at").merge(yield(row.attributes)) }
      rows.klass.insert_all!(copied) if copied.any?
    end

    def share_birth
      self.class.where(user_id: user_id).where.not(id: id).update_all(birth_year: birth_year, birth_month: birth_month, updated_at: Time.current)
    end
end
