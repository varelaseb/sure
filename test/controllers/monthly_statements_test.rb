require "test_helper"

class MonthlyStatementsTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
    sign_in @user = users(:family_admin)
    @family = @user.family
    @account = accounts(:depository)
  end

  test "setting the statement day shows it on the Statements page" do
    patch account_statements_statement_day_url, params: { statement_day: { day: 8 } }
    follow_redirect!

    assert_equal 8, @family.reload.statement_day
    assert_select "[data-testid=statement-day] input[value='8']"
    assert_includes response.body, I18n.t("account_statements.monthly.statement_day_set", day: "8th")
  end

  test "the Statements page lists each account due with an Upload into its PDF import" do
    @account.update!(monthly_statement: true)
    @family.update_statement_day(1)

    get account_statements_url

    assert_select "[data-testid=due-statement-row]", count: 1, text: /#{@account.name}/
    assert_select "[data-testid=due-statement-upload][href=?]", new_import_path(type: "PdfImport", account_id: @account.id)
  end

  test "the Statements page says every monthly statement is in when none is due" do
    @account.update!(monthly_statement: true)
    @family.update_statement_day(1)
    statement = AccountStatement.create_from_upload!(family: @family, account: @account, file: uploaded_file(filename: "last.csv", content_type: "text/csv"))
    last_month = Date.current.prev_month
    statement.update!(period_start_on: last_month.beginning_of_month, period_end_on: last_month.end_of_month)

    get account_statements_url

    assert_select "[data-testid=statements-all-in]"
    assert_select "[data-testid=due-statement-row]", count: 0
  end

  test "turning on an account's monthly statement makes last month read Due" do
    @family.update_statement_day(1)

    patch account_monthly_statement_url(@account), params: { account: { monthly_statement: "1" } }
    follow_redirect!

    assert @account.reload.monthly_statement?
    assert_select "[data-testid=coverage-due]", text: /#{I18n.l(Date.current.prev_month, format: "%b %Y")}/
  end

  test "PDF import opened from a due statement names its account" do
    ImportsController.any_instance.stubs(:document_upload_supported_extensions).returns([ ".pdf" ])

    get new_import_url(type: "PdfImport", account_id: @account.id)

    assert_select "[data-testid=pdf-import-account]", text: /#{@account.name}/
    assert_select "input[type=hidden][name='import[account_id]'][value=?]", @account.id
  end
end
