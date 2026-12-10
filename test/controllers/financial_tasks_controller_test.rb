require "test_helper"
require Rails.root.join("test/support/financial_tasks_test_helper").to_s

class FinancialTasksControllerTest < ActionDispatch::IntegrationTest
  include FinancialTasksTestHelper

  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @kind = financial_task_kinds(:pay_card)
    ensure_tailwind_build
  end

  test "the page is the owner's alone" do
    sign_in users(:family_member)

    get financial_tasks_url

    assert_redirected_to accounts_path
  end

  test "a bill coming due shows its due date, amount, the task that pays it, and Do it" do
    occurrence = create_due_bill(family: @family, name: "Bancolombia Visa", amount: 1842.3, due_in: 3, kind: @kind)

    get financial_tasks_url

    assert_response :success
    assert_select "##{ActionView::RecordIdentifier.dom_id(occurrence, :coming_due)}" do
      assert_select "p", text: "Bancolombia Visa"
      assert_select "p", text: I18n.t("financial_tasks.index.due", date: I18n.l(occurrence.due_on, format: "%b %-d"), kind: @kind.name)
      assert_select "span", text: "$1,842.30"
      assert_select "form[action=?] button", financial_task_kind_runs_path(@kind, occurrence_id: occurrence.id), text: "Do it"
    end
  end

  test "with only an autopay bill coming due, Coming due says nothing is due to pay by hand" do
    occurrence = create_due_bill(family: @family, name: "Autopay card", amount: 300, due_in: 3, kind: @kind)
    occurrence.recurring_transaction.update_column(:autopay, true)

    get financial_tasks_url

    assert_select "p", text: I18n.t("financial_tasks.index.nothing_due")
    assert_select "##{ActionView::RecordIdentifier.dom_id(occurrence, :coming_due)}", count: 0
  end

  test "Do it on a bill puts the bill and the run with Aside since that minute" do
    occurrence = create_due_bill(family: @family, name: "Bancolombia Visa", amount: 300, due_in: 3, kind: @kind)
    travel_to Time.current.change(hour: 10, min: 42) do
      assert_difference -> { @family.financial_task_runs.with_aside.count }, 1 do
        post financial_task_kind_runs_url(@kind, occurrence_id: occurrence.id)
      end
      assert_redirected_to financial_tasks_path

      get financial_tasks_url

      run = @family.financial_task_runs.with_aside.sole
      assert_select "##{ActionView::RecordIdentifier.dom_id(occurrence, :coming_due)}" do
        assert_select "span", text: "With Aside"
        assert_select "button", text: "Do it", count: 0
      end
      assert_select "##{ActionView::RecordIdentifier.dom_id(run)}" do
        assert_select "p", text: "Bancolombia Visa · Started today, 10:42"
        assert_select "span", text: "With Aside"
      end
    end
  end

  test "a second Do it while the task is with Aside is refused" do
    @kind.start_run!

    assert_no_difference -> { FinancialTaskRun.count } do
      post financial_task_kind_runs_url(@kind)
    end
    assert_equal I18n.t("financial_task_runs.create.already_with_aside"), flash[:alert]
  end

  test "a done run shows its summary, and its task as last run that day" do
    run = financial_task_runs(:paid)

    get financial_tasks_url

    assert_select "##{ActionView::RecordIdentifier.dom_id(run)}" do
      assert_select "p", text: run.report.summary
      assert_select "span", text: "Done"
    end
    day = I18n.l(run.started_at.to_date, format: "%b %-d")
    assert_select "##{ActionView::RecordIdentifier.dom_id(@kind)} span", text: "Last run #{day}"
  end

  test "pressing a done run opens each step, the wait, the approved payment, the script change and the Aside link" do
    run = financial_task_runs(:paid)

    get financial_tasks_url

    assert_select "details summary ##{ActionView::RecordIdentifier.dom_id(run)}"
    assert_select "##{ActionView::RecordIdentifier.dom_id(run, :report)}" do
      assert_select "li", 4
      assert_select "li", text: "Waited on you for the Clave Dinámica from your phone: 3 minutes"
      amount = Money.new(1_756_900, "COP").format
      assert_select "li", text: "Your approval of #{amount} to Bancolombia Visa from Bancolombia Ahorros, approved 19:38, signed"
      assert_select "p", text: /Script changed: the Pay card button moved under Pagos\./
      assert_select "a[href=?]", "https://aside.example.com/tasks/1", text: "Open in Aside"
    end
  end

  test "a stopped run shows the step and what Aside needs, and its task's Do it is back" do
    run = financial_task_runs(:stopped)

    get financial_tasks_url

    assert_select "##{ActionView::RecordIdentifier.dom_id(run)}" do
      assert_select "p", text: "Stopped at sign-in: the VPN was off. Turn it on, then press Do it again."
      assert_select "span", text: "Stopped"
    end
    assert_select "##{ActionView::RecordIdentifier.dom_id(run.kind)} button", text: "Do it"
  end

  test "a run Aside could not be reached for reads so, and its task's Do it is back" do
    run = @kind.start_run!
    run.unreachable!

    get financial_tasks_url

    assert_select "##{ActionView::RecordIdentifier.dom_id(run)} p", text: "Aside could not be reached."
    assert_select "##{ActionView::RecordIdentifier.dom_id(@kind)} button", text: "Do it"
  end
end
