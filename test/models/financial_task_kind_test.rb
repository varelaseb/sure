require "test_helper"
require Rails.root.join("test/support/financial_tasks_test_helper").to_s

class FinancialTaskKindTest < ActiveSupport::TestCase
  include FinancialTasksTestHelper

  setup do
    @family = families(:dylan_family)
    @user = users(:family_admin)
    @kind = financial_task_kinds(:pay_card)
  end

  test "coming due lists open occurrences a kind pays within 14 days or past due, earliest first" do
    later = create_due_bill(family: @family, name: "CRA instalment", amount: 1250, due_in: 5, kind: @kind)
    soon = create_due_bill(family: @family, name: "Bancolombia Visa", amount: 300, due_in: 3, kind: @kind)
    past = create_due_bill(family: @family, name: "Water", amount: 40, due_in: -2, kind: @kind)
    create_due_bill(family: @family, name: "Far off", amount: 10, due_in: 15, kind: @kind)
    create_due_bill(family: @family, name: "No task", amount: 20, due_in: 2)

    assert_equal [ past, soon, later ], FinancialTaskKind.coming_due(@family, user: @user)
  end

  test "coming due leaves out a bill on autopay and one its matching transaction paid" do
    autopay = create_due_bill(family: @family, name: "Autopay card", amount: 300, due_in: 3, kind: @kind)
    autopay.recurring_transaction.update_column(:autopay, true)
    paid = create_due_bill(family: @family, name: "Paid card", amount: 300, due_in: 3, kind: @kind)
    RecurringTransaction::Allocator.new(paid).allocate!(amount: "300")

    assert_empty FinancialTaskKind.coming_due(@family, user: @user)
  end

  test "a bill on autopay is never paid by a task" do
    bill = create_due_bill(family: @family, name: "Autopay card", amount: 300, due_in: 3, autopay: true).recurring_transaction

    assert_not @kind.kind_bills.build(recurring_transaction: bill).valid?
    assert_not_includes FinancialTaskKind.payable_bills(@family, user: @user), bill
  end

  test "a bill is paid by one kind at most" do
    bill = create_due_bill(family: @family, name: "Card", amount: 300, due_in: 3, kind: @kind).recurring_transaction
    other = financial_task_kinds(:fetch_statement)

    assert_includes FinancialTaskKind.payable_bills(@family, user: @user, kind: @kind), bill
    assert_not_includes FinancialTaskKind.payable_bills(@family, user: @user, kind: other), bill
    assert_not other.kind_bills.build(recurring_transaction: bill).valid?
  end

  test "Do it starts a run with Aside for the bill, and is refused while that run is with Aside" do
    occurrence = create_due_bill(family: @family, name: "Card", amount: 300, due_in: 3, kind: @kind)

    run = @kind.start_run!(occurrence: occurrence)

    assert run.with_aside?
    assert_equal occurrence.recurring_transaction, run.recurring_transaction
    assert_equal "Pay Bancolombia card", run.kind_name
    assert_equal run, @kind.reload.run_with_aside
    assert_raises(ActiveRecord::RecordInvalid) { @kind.start_run! }
  end

  test "Do it on a bill the kind does not pay is refused" do
    occurrence = create_due_bill(family: @family, name: "Elsewhere", amount: 30, due_in: 3)

    assert_raises(FinancialTaskKind::BillNotPaid) { @kind.start_run!(occurrence: occurrence) }
  end

  test "removing a kind keeps its runs" do
    run = financial_task_runs(:paid)

    @kind.destroy!

    assert_nil run.reload.kind
    assert_equal "Pay Bancolombia card", run.kind_name
  end
end
