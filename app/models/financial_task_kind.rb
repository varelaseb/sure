# One thing the owner has Aside do, named in his words, such as Pay
# Bancolombia card; it may pay one or more bills
# (docs/specs/financial-tasks.spec.html#what).
class FinancialTaskKind < ApplicationRecord
  # How far ahead Coming due looks.
  COMING_DUE_DAYS = 14

  # Do it on a bill this kind does not pay.
  class BillNotPaid < StandardError; end

  belongs_to :family
  has_many :kind_bills, class_name: "FinancialTaskKindBill", dependent: :destroy, inverse_of: :kind
  has_many :bills, through: :kind_bills, source: :recurring_transaction
  has_many :runs, class_name: "FinancialTaskRun", dependent: :nullify, inverse_of: :kind

  normalizes :name, with: ->(name) { name.to_s.squish }

  validates :name, presence: true, uniqueness: { scope: :family_id, case_sensitive: false }

  scope :alphabetically, -> { order(Arel.sql("LOWER(financial_task_kinds.name)")) }

  # The bills a kind may pay: the family's payable bills not on autopay that
  # `user` can see and no other kind pays.
  def self.payable_bills(family, user:, kind: nil)
    taken = FinancialTaskKindBill.joins(:kind).where(financial_task_kinds: { family_id: family.id })
    taken = taken.where.not(financial_task_kind_id: kind.id) if kind&.persisted?

    family.recurring_transactions.payable.needs_action
          .merge(RecurringTransaction.accessible_by(user))
          .where.not(id: taken.select(:recurring_transaction_id))
  end

  # Each open occurrence of a bill not on autopay that one of the family's
  # kinds pays, due within COMING_DUE_DAYS or past due, earliest first. Read
  # as the Bills page reads occurrences: an occurrence is paid by its matching
  # transaction, so a fully covered one drops out.
  def self.coming_due(family, user:, today: Date.current)
    occurrences = family.recurring_occurrences.open_status
                        .joins(recurring_transaction: :financial_task_kind_bill)
                        .merge(RecurringTransaction.payable.needs_action)
                        .merge(RecurringTransaction.accessible_by(user))
                        .where("#{RecurringOccurrence::EFFECTIVE_DUE_ON_SQL} <= ?", today + COMING_DUE_DAYS)
                        .includes(recurring_transaction: [ { financial_task_kind_bill: :kind }, :merchant ])
                        .to_a

    RecurringOccurrence.preload_confirmed_allocated(occurrences)
    occurrences.select { |occurrence| occurrence.remaining_amount.positive? }
               .sort_by { |occurrence| [ occurrence.effective_due_on, occurrence.recurring_transaction.display_name.to_s ] }
  end

  # The run with Aside, if any: a kind has at most one at a time.
  def run_with_aside
    runs.find(&:with_aside?)
  end

  def last_finished_run
    runs.reject(&:with_aside?).max_by(&:started_at)
  end

  # Starts a run with Aside, for a bill occurrence this kind pays or for the
  # kind alone. Refused while the kind already has a run with Aside.
  def start_run!(occurrence: nil)
    raise BillNotPaid if occurrence && !occurrence.recurring_transaction_id.in?(bill_ids)

    runs.create!(
      family: family,
      kind_name: name,
      recurring_occurrence: occurrence,
      recurring_transaction: occurrence&.recurring_transaction,
      started_at: Time.current
    )
  end
end
