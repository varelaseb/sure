require "test_helper"
require Rails.root.join("test/support/financial_tasks_test_helper").to_s

class FinancialTaskKindsControllerTest < ActionDispatch::IntegrationTest
  include FinancialTasksTestHelper

  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @family.financial_task_kinds.destroy_all
    ensure_tailwind_build
  end

  test "an added task is listed as never run with its Do it" do
    get financial_tasks_url
    assert_select "p", text: I18n.t("financial_tasks.index.no_tasks")

    post financial_task_kinds_url, params: { financial_task_kind: { name: "Pay Bancolombia card" } }
    assert_redirected_to financial_tasks_path

    kind = FinancialTaskKind.where(family: @family).sole
    get financial_tasks_url
    assert_select "##{ActionView::RecordIdentifier.dom_id(kind)}" do
      assert_select "p", text: "Pay Bancolombia card"
      assert_select "span", text: "Never run"
      assert_select "button", text: "Do it"
    end
  end

  test "a task pays the bills chosen on it, and only ones it may pay" do
    bill = create_due_bill(family: @family, name: "Bancolombia Visa", amount: 300, due_in: 3).recurring_transaction
    autopay = create_due_bill(family: @family, name: "Autopay", amount: 30, due_in: 3, autopay: true).recurring_transaction

    get new_financial_task_kind_url
    assert_select "input[type=checkbox][value=?]", bill.id
    assert_select "input[type=checkbox][value=?]", autopay.id, count: 0

    post financial_task_kinds_url, params: { financial_task_kind: { name: "Pay card", bill_ids: [ "", bill.id, autopay.id ] } }

    assert_equal [ bill ], FinancialTaskKind.where(family: @family).sole.bills
  end

  test "renaming a task and clearing its bills" do
    kind = @family.financial_task_kinds.create!(name: "Pay card")
    create_due_bill(family: @family, name: "Visa", amount: 300, due_in: 3, kind: kind)

    patch financial_task_kind_url(kind), params: { financial_task_kind: { name: "Pay Visa", bill_ids: [ "" ] } }

    assert_equal "Pay Visa", kind.reload.name
    assert_empty kind.bills
  end

  test "a task named like another is refused" do
    @family.financial_task_kinds.create!(name: "Pay card")

    post financial_task_kinds_url, params: { financial_task_kind: { name: "pay card" } }

    assert_redirected_to financial_tasks_path
    assert flash[:alert].present?
    assert_equal 1, FinancialTaskKind.where(family: @family).count
  end

  test "removing a task" do
    kind = @family.financial_task_kinds.create!(name: "Pay card")

    delete financial_task_kind_url(kind)

    assert_not FinancialTaskKind.exists?(kind.id)
  end

  test "another family's task cannot be reached" do
    other = families(:empty).financial_task_kinds.create!(name: "Theirs")

    patch financial_task_kind_url(other), params: { financial_task_kind: { name: "Mine" } }

    assert_response :not_found
    assert_equal "Theirs", other.reload.name
  end
end
