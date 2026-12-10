# A bill with exactly one open occurrence, due `due_in` days from today, for
# the Financial tasks tests. The generator's own occurrences are dropped so
# Coming due reads only the one the test names.
module FinancialTasksTestHelper
  def create_due_bill(family:, name:, amount:, due_in:, kind: nil, autopay: false, currency: "USD")
    bill = family.recurring_transactions.create!(
      account: accounts(:depository), name: name, amount: amount, dedup_scope: "#{name} #{amount}",
      currency: currency, expected_day_of_month: Date.current.day, last_occurrence_date: 1.month.ago.to_date,
      next_expected_date: Date.current, status: "active", autopay: autopay
    )
    bill.recurring_occurrences.delete_all
    due = Date.current + due_in
    occurrence = bill.recurring_occurrences.create!(family: family, original_due_on: due, due_on: due, currency: currency)
    kind.kind_bills.create!(recurring_transaction: bill) if kind
    occurrence
  end
end
