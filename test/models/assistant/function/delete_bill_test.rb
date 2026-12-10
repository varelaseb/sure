require "test_helper"

class Assistant::Function::DeleteBillTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @family = @user.family
    @family.recurring_transactions.destroy_all
    @bill = create_bill(manual: true)
  end

  test "a declared bill is deleted outright, with its payments" do
    occurrence_ids = @bill.recurring_occurrences.pluck(:id)

    result = call_tool(@bill)

    assert result[:deleted], result[:error]
    assert_equal "Typo Bill", result[:bill][:name]
    assert_not RecurringTransaction.exists?(@bill.id)
    assert_not RecurringOccurrence.exists?(id: occurrence_ids)
  end

  test "a detected bill is ended, as the page leaves it, so the next sync does not rebuild it" do
    detected = create_bill(manual: false, name: "City Water")

    assert call_tool(detected)[:deleted]

    assert_equal "ended", detected.reload.status
  end

  test "a read-only account share cannot delete a bill" do
    @bill.update!(account: accounts(:credit_card))

    result = Assistant::Function::DeleteBill.new(users(:family_member)).call("bill_id" => @bill.id)

    assert_match(/read-only/, result[:error])
    assert RecurringTransaction.exists?(@bill.id)
  end

  test "the change log records the deletion" do
    request = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "call_1", call_id: "call_1", function_name: "delete_bill", function_args: { bill_id: @bill.id }.to_json
    )
    caller = Assistant::FunctionToolCaller.new([ Assistant::Function::DeleteBill.new(@user) ])

    log = capture_log { caller.fulfill_requests([ request ], message: messages(:chat1_user)) }

    line = log.lines.filter_map { |l| JSON.parse(l.split(Assistant::ChangeLog::LOG_TAG, 2).last) if l.include?(Assistant::ChangeLog::LOG_TAG) }
              .find { |l| l["type"] == "RecurringTransaction" }
    assert_equal [ "delete_bill", "removed" ], [ line["tool"], line["change"] ]
  end

  private
    def call_tool(bill)
      Assistant::Function::DeleteBill.new(@user).call("bill_id" => bill.id)
    end

    def create_bill(manual:, name: "Typo Bill")
      due = Date.current + 3
      bill = @family.recurring_transactions.create!(
        name: name, account: accounts(:depository), amount: 10, currency: "USD",
        dedup_scope: name.parameterize, bill_type: "bill", expected_day_of_month: due.day,
        anchor_date: due, last_occurrence_date: 1.month.ago.to_date, next_expected_date: due,
        status: "active", manual: manual
      )
      bill.recurring_occurrences.find_or_create_by!(family: @family, original_due_on: due) do |occurrence|
        occurrence.due_on = due
        occurrence.currency = "USD"
        occurrence.status = "scheduled"
      end
      bill
    end

    def capture_log
      io = StringIO.new
      original = Rails.logger
      Rails.logger = ActiveSupport::Logger.new(io)
      yield
      io.string
    ensure
      Rails.logger = original
    end
end
