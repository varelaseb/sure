# The loan or card whose monthly interest a bill is. A debt keeps one live
# Interest bill; ended ones stay as history.
class AddDebtAccountToRecurringTransactions < ActiveRecord::Migration[8.1]
  def change
    add_reference :recurring_transactions, :debt_account, type: :uuid,
                  foreign_key: { to_table: :accounts, on_delete: :cascade },
                  index: { unique: true, where: "status <> 'ended'",
                           name: "index_recurring_transactions_on_live_debt_account" }
  end
end
