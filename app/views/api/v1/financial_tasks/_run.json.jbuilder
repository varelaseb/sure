# frozen_string_literal: true

json.id run.id
json.state run.state
json.kind do
  json.id run.financial_task_kind_id
  json.name run.kind_name
end
json.first_run run.first_run?
json.started_at run.started_at.iso8601
json.taken_at run.taken_at&.iso8601
json.finished_at run.finished_at&.iso8601

bill = run.recurring_transaction
if bill
  occurrence = run.recurring_occurrence
  amount = occurrence ? occurrence.remaining_amount_money : Money.new(bill.amount.abs, bill.currency)

  json.bill do
    json.id bill.id
    json.occurrence_id occurrence&.id
    json.payee bill.display_name
    json.amount amount.amount.to_s("F")
    json.currency amount.currency.iso_code
    json.due_on occurrence&.effective_due_on&.iso8601
    if bill.account
      json.account do
        json.id bill.account.id
        json.name bill.account.name
      end
    else
      json.account nil
    end
  end
else
  json.bill nil
end

json.report run.report.to_h
