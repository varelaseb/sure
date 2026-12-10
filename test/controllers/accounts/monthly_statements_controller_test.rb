require "test_helper"

class Accounts::MonthlyStatementsControllerTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
    sign_in users(:statements_owner)
    @account = accounts(:cop_savings)
  end

  test "turning on an account's monthly statement checks its switch" do
    get account_url(@account, tab: "statements")
    assert_select "[data-testid=monthly-statement] input[type=checkbox]:not([checked])"

    patch account_monthly_statement_url(@account), params: { account: { monthly_statement: "1" } }
    follow_redirect!

    assert @account.reload.monthly_statement?
    assert_select "[data-testid=monthly-statement] input[type=checkbox][checked]"
  end

  test "turning it off takes the account off the monthly statements" do
    @account.update!(monthly_statement: true)

    patch account_monthly_statement_url(@account), params: { account: { monthly_statement: "0" } }

    assert_redirected_to account_url(@account, tab: "statements")
    assert_not @account.reload.monthly_statement?
  end

  test "another family's account cannot be switched" do
    patch account_monthly_statement_url(accounts(:depository)), params: { account: { monthly_statement: "1" } }

    assert_response :not_found
    assert_not accounts(:depository).reload.monthly_statement?
  end
end
