# frozen_string_literal: true

json.data @occurrences do |occurrence|
  bill = occurrence.recurring_transaction
  kind = bill.financial_task_kind_bill.kind
  amount = occurrence.remaining_amount_money

  json.occurrence_id occurrence.id
  json.bill do
    json.id bill.id
    json.name bill.display_name
  end
  json.amount amount.amount.to_s("F")
  json.currency amount.currency.iso_code
  json.due_on occurrence.effective_due_on.iso8601
  json.kind do
    json.id kind.id
    json.name kind.name
  end
  json.run_started @started_occurrence_ids.include?(occurrence.id)
end
