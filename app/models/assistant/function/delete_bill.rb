# frozen_string_literal: true

# Deletes a bill as its page's Delete does (RecurringTransactionsController#destroy,
# through RecurringTransaction#remove!).
class Assistant::Function::DeleteBill < Assistant::Function
  self.changes_data = true

  include Assistant::Function::BillsSupport

  class << self
    def name
      "delete_bill"
    end

    def description
      <<~INSTRUCTIONS
        Delete a bill, subscription or income schedule, with its payments.
        No tool brings it back. To stop a bill for now, use update_bill with
        status "paused" instead.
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
        bill_id: { type: "string", description: "The bill's id, exactly as returned by get_bills." }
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

    snapshot = serialize_series(series).except(:status)
    series.remove!

    { deleted: true, bill: snapshot }
  rescue ActiveRecord::RecordNotDestroyed, ActiveRecord::RecordInvalid => e
    { error: "#{series.display_name} was not deleted: #{e.message}", hint: "Do not retry. Tell the user what blocked it." }
  end
end
