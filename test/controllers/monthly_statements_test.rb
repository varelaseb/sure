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
    assert_select "[data-testid=statement-day-summary]", text: I18n.t("account_statements.monthly.statement_day_set", day: "8th")
  end

  test "the Statements page says how to put an account on when none is" do
    get account_statements_url

    assert_select "[data-testid=monthly-statements-none]"
  end

  test "the Statements page drops the how-to once an account is on" do
    @account.update!(monthly_statement: true)

    get account_statements_url

    assert_select "[data-testid=monthly-statements-none]", count: 0
  end

  test "turning on an account's monthly statement checks its switch" do
    @family.update_statement_day(1)

    patch account_monthly_statement_url(@account), params: { account: { monthly_statement: "1" } }
    follow_redirect!

    assert @account.reload.monthly_statement?
    assert_select "[data-testid=monthly-statement] input[type=checkbox][checked]"
  end
end
