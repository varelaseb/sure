# A bill a task kind pays. A bill is paid by at most one kind, and a bill on
# autopay by none (docs/specs/financial-tasks.spec.html#what).
class FinancialTaskKindBill < ApplicationRecord
  belongs_to :kind, class_name: "FinancialTaskKind", foreign_key: :financial_task_kind_id, inverse_of: :kind_bills
  belongs_to :recurring_transaction

  validates :recurring_transaction_id, uniqueness: true
  validate :bill_in_kind_family
  validate :bill_not_on_autopay

  private
    def bill_in_kind_family
      return if recurring_transaction.nil? || kind.nil?

      errors.add(:recurring_transaction, :invalid) unless recurring_transaction.family_id == kind.family_id
    end

    def bill_not_on_autopay
      errors.add(:recurring_transaction, :autopay) if recurring_transaction&.autopay?
    end
end
