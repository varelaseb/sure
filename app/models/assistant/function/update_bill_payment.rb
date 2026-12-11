# frozen_string_literal: true

# Changes one open payment of a bill, as the payment's own page does
# (RecurringOccurrencesController): move it to a later date (snooze), set its
# expected amount (override_amount), skip it, or reopen a skipped one. The
# bill's schedule is left as it is.
class Assistant::Function::UpdateBillPayment < Assistant::Function
  self.changes_data = true

  include Assistant::Function::BillsSupport

  class << self
    def name
      "update_bill_payment"
    end

    def description
      <<~INSTRUCTIONS
        Change one open payment of a bill, leaving the rest of its schedule
        alone: move it to a later date, set what it is expected to cost, skip
        it, or reopen a skipped one (skip false). To change every payment, use
        update_bill.

        occurrence_due_on picks the payment by its due date (get_bill_details
        lists open ones, and skipped ones in its history); omitted, the bill's
        current payment is used. Reopening needs it.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[bill_id],
      properties: {
        bill_id: { type: "string", description: "The bill's id, exactly as returned by get_bills." },
        occurrence_due_on: { type: "string", description: "Due date (YYYY-MM-DD) of the open payment. Defaults to the current one." },
        move_to: { type: "string", description: "Later date it is now due, YYYY-MM-DD." },
        amount: { type: "number", minimum: 0.01, description: "Expected amount of this payment only, a positive magnitude." },
        skip: { type: "boolean", description: "true to skip this open payment; false to reopen this skipped one." }
      }
    )
  end

  def progress_label(params = {})
    name = lookup_bill_name(progress_param(params, "bill_id"))
    name ? progress_t(:progress_named, name:) : progress_t
  end

  def call(params = {})
    return recurring_disabled_result if recurring_disabled?

    series, error = find_writable_series(params["bill_id"])
    return error if error

    skip_value = ActiveModel::Type::Boolean.new.cast(params["skip"])
    skip = skip_value == true
    reopen = skip_value == false

    occurrence, error = if reopen
      resolve_skipped_occurrence(series, params["occurrence_due_on"])
    else
      resolve_open_occurrence(series, params["occurrence_due_on"])
    end
    return error if error

    move_to = nil
    if params.key?("move_to")
      move_to = parse_date(params["move_to"])
      return { error: "move_to is not a valid date", hint: "Use YYYY-MM-DD." } unless move_to
      if move_to <= occurrence.due_on
        return {
          error: "move_to must be after the payment's due date, #{occurrence.due_on.iso8601}",
          hint: "A payment moves only later. To bring a bill's day forward, use update_bill."
        }
      end
    end

    amount = nil
    if params.key?("amount")
      amount = BigDecimal(params["amount"].to_s, exception: false)
      unless amount&.finite? && amount.positive?
        return { error: "amount must be a positive number", hint: "Pass the payment's expected magnitude." }
      end
    end

    if move_to.nil? && amount.nil? && !skip && !reopen
      return { error: "Nothing to change", hint: "Pass move_to, amount or skip." }
    end

    changed = []
    RecurringOccurrence.transaction do
      if reopen
        occurrence.reopen!
        changed << "reopened"
      end
      if amount
        occurrence.override_amount!(amount)
        changed << "amount"
      end
      if move_to
        occurrence.snooze!(move_to)
        changed << "due_on"
      end
      if skip
        occurrence.skip!
        changed << "skipped"
      end
    end

    { updated: true, changed_fields: changed, bill: series.display_name,
      occurrence: serialize_occurrence(occurrence.reload).merge(status: occurrence.status, moved_to: occurrence.snoozed_until&.iso8601) }
  rescue ActiveRecord::RecordInvalid => e
    { error: e.record.errors.full_messages.to_sentence, hint: "Fix the named fields and retry once." }
  end

  private
    def resolve_open_occurrence(series, due_on)
      if due_on.present?
        date = parse_date(due_on)
        return [ nil, { error: "occurrence_due_on is not a valid date", hint: "Use YYYY-MM-DD." } ] unless date

        occurrence = series.recurring_occurrences.open_status.find_by(due_on: date)
        return [ occurrence, nil ] if occurrence

        return [ nil, {
          error: "No open payment of #{series.display_name} is due on #{date.iso8601}",
          hint: "Call get_bill_details for its open due dates and retry once with one of them."
        } ]
      end

      occurrence = series.current_occurrence
      return [ occurrence, nil ] if occurrence&.scheduled?

      [ nil, { error: "#{series.display_name} has no open payment", hint: "Use get_bill_details to see its state." } ]
    end

    # The payment page reopens any closed payment; this reopens only a skipped
    # one, the undo of skip, so a paid or missed payment keeps its record.
    def resolve_skipped_occurrence(series, due_on)
      date = parse_date(due_on) if due_on.present?
      unless date
        return [ nil, {
          error: "Reopening a payment needs occurrence_due_on, the skipped payment's due date",
          hint: "Call get_bill_details: its history lists skipped payments with their due dates."
        } ]
      end

      occurrence = series.recurring_occurrences.skipped.find_by(due_on: date)
      return [ occurrence, nil ] if occurrence

      [ nil, {
        error: "No skipped payment of #{series.display_name} is due on #{date.iso8601}",
        hint: "Call get_bill_details: its history lists skipped payments with their due dates."
      } ]
    end

    def parse_date(value)
      Date.iso8601(value.to_s)
    rescue Date::Error
      nil
    end
end
