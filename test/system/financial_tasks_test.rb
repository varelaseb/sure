require "application_system_test_case"
require Rails.root.join("test/support/financial_tasks_test_helper").to_s

class FinancialTasksTest < ApplicationSystemTestCase
  include FinancialTasksTestHelper

  PHONE = [ 390, 844 ].freeze

  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @kind = financial_task_kinds(:pay_card)
    @occurrence = create_due_bill(family: @family, name: "Bancolombia Visa", amount: 300, due_in: 3, kind: @kind)
  end

  # acceptance-do-it, acceptance-run-detail
  test "Do it on a bill puts it with Aside, and pressing a done run opens its report" do
    visit financial_tasks_path

    within "##{dom_id(@occurrence, :coming_due)}" do
      click_on "Do it"
      assert_text "With Aside"
      assert_no_button "Do it"
    end
    run = @family.financial_task_runs.with_aside.sole
    assert_selector "##{dom_id(run)}", text: "Started today"

    report = "##{dom_id(financial_task_runs(:paid), :report)}"
    assert_no_selector report
    find("##{dom_id(financial_task_runs(:paid))}").click
    within report do
      assert_text "Waited on you for the Clave Dinámica from your phone: 3 minutes"
      assert_link "Open in Aside"
    end
  end

  # acceptance-phone
  test "on a phone the page shows Coming due and Runs with no Do it" do
    page.driver.browser.manage.window.resize_to(*PHONE)
    visit financial_tasks_path

    assert_selector "##{dom_id(@occurrence, :coming_due)}", text: "Bancolombia Visa"
    assert_selector "##{dom_id(financial_task_runs(:paid))}", text: financial_task_runs(:paid).report.summary
    assert_no_button "Do it"
    assert_no_link "Add task"
  end

  private
    def dom_id(...) = ActionView::RecordIdentifier.dom_id(...)
end
