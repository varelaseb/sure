require "test_helper"

class Assistant::Function::UpdateBillPaymentTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @family = @user.family
    @family.recurring_transactions.destroy_all
    due = Date.current + 3
    @series = @family.recurring_transactions.create!(
      name: "Card minimum", account: accounts(:depository), amount: 100, currency: "USD",
      status: "active", bill_type: "bill", manual: true, dedup_scope: "card-min",
      expected_day_of_month: due.day, last_occurrence_date: 1.month.ago.to_date, next_expected_date: due
    )
    @series.recurring_occurrences.destroy_all
    @occurrence = @series.recurring_occurrences.create!(
      family: @family, original_due_on: due, due_on: due, currency: "USD", expected_amount: 100, status: "scheduled"
    )
  end

  test "moves one payment to a later date and leaves the schedule alone" do
    later = @occurrence.due_on + 7
    day = @series.expected_day_of_month

    result = call_tool("occurrence_due_on" => @occurrence.due_on.iso8601, "move_to" => later.iso8601)

    assert result[:updated], result[:error]
    assert_equal later, @occurrence.reload.effective_due_on
    assert_equal day, @series.reload.expected_day_of_month
  end

  test "a payment cannot move earlier" do
    result = call_tool("move_to" => (@occurrence.due_on - 1).iso8601)

    assert_match(/after the payment's due date/, result[:error])
    assert_nil @occurrence.reload.snoozed_until
  end

  test "sets one payment's amount" do
    assert call_tool("amount" => 250)[:updated]

    assert_equal 250, @occurrence.reload.expected_amount
  end

  test "skips one payment" do
    assert call_tool("skip" => true)[:updated]

    assert @occurrence.reload.skipped?
  end

  test "skip false reopens a skipped payment, as the payment page does" do
    @occurrence.skip!

    result = call_tool("occurrence_due_on" => @occurrence.due_on.iso8601, "skip" => false)

    assert result[:updated], result[:error]
    assert_equal [ "reopened" ], result[:changed_fields]
    assert @occurrence.reload.scheduled?
    assert_nil @occurrence.closed_at
  end

  test "reopening needs the skipped payment's due date" do
    @occurrence.skip!

    assert_match(/needs occurrence_due_on/, call_tool("skip" => false)[:error])
    assert @occurrence.reload.skipped?
  end

  test "only a skipped payment reopens, never a paid one" do
    @occurrence.close!("paid", source: "user")

    result = call_tool("occurrence_due_on" => @occurrence.due_on.iso8601, "skip" => false)

    assert_match(/No skipped payment/, result[:error])
    assert @occurrence.reload.paid?
  end

  test "an unknown due date names where to find the open ones" do
    result = call_tool("occurrence_due_on" => (@occurrence.due_on + 1).iso8601, "skip" => true)

    assert_match(/No open payment/, result[:error])
  end

  test "a read-only account share cannot change a payment" do
    @series.update!(account: accounts(:credit_card))

    result = Assistant::Function::UpdateBillPayment.new(users(:family_member)).call("bill_id" => @series.id, "skip" => true)

    assert_match(/read-only/, result[:error])
    assert @occurrence.reload.scheduled?
  end

  private
    def call_tool(params)
      Assistant::Function::UpdateBillPayment.new(@user).call({ "bill_id" => @series.id.to_s }.merge(params))
    end
end
