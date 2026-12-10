require "test_helper"

class AccountStatements::StatementDaysControllerTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
    sign_in @user = users(:statements_owner)
  end

  test "setting the statement day shows monthly statements ready on that day" do
    get account_statements_url
    assert_select "[data-testid=statement-day-summary]", text: I18n.t("account_statements.monthly.statement_day_unset")

    patch account_statements_statement_day_url, params: { statement_day: { day: "8" } }
    follow_redirect!

    assert_equal 8, @user.family.reload.statement_day
    assert_select "[data-testid=statement-day] input[value='8']"
    assert_select "[data-testid=statement-day-summary]", text: I18n.t("account_statements.monthly.statement_day_set", day: "8th")
  end

  test "a day outside a month leaves the statement day unchanged" do
    @user.family.update!(statement_day: 5)

    patch account_statements_statement_day_url, params: { statement_day: { day: "32" } }

    assert_redirected_to account_statements_url
    assert_equal I18n.t("account_statements.statement_days.update.invalid"), flash[:alert]
    assert_equal 5, @user.family.reload.statement_day
  end

  test "a guest cannot set the statement day" do
    sign_in users(:intro_user)

    patch account_statements_statement_day_url, params: { statement_day: { day: "8" } }

    assert_redirected_to accounts_url
    assert_nil families(:empty).reload.statement_day
  end

  test "the Statements page says how to put an account on until one is" do
    get account_statements_url
    assert_select "[data-testid=monthly-statements-none]"

    accounts(:cop_savings).update!(statement_cadence: "monthly")
    get account_statements_url
    assert_select "[data-testid=monthly-statements-none]", count: 0
  end
end
