require "test_helper"
require Rails.root.join("test/support/card_family").to_s

class Accounts::MonthlyStatementsControllerTest < ActionDispatch::IntegrationTest
  include CardFamily

  NO_TEXT_PDF = "%PDF-1.4 scanned statement".freeze

  setup do
    ensure_tailwind_build
    sign_in users(:statements_owner)
    @account = accounts(:cop_savings)
  end

  test "choosing each month puts the account on the monthly statements" do
    get account_url(@account, tab: "statements")
    assert_select "[data-testid=statement-cadence] [value=''][aria-pressed=true]"

    patch account_monthly_statement_url(@account), params: { account: { statement_cadence: "monthly" } }
    follow_redirect!

    assert @account.reload.statements_monthly?
    assert_select "[data-testid=statement-cadence] [value=monthly][aria-pressed=true]"
  end

  test "choosing each quarter shows the account's statement comes in each quarter" do
    @account.update!(statement_cadence: "monthly")

    patch account_monthly_statement_url(@account), params: { account: { statement_cadence: "quarterly" } }
    follow_redirect!

    assert @account.reload.statements_quarterly?
    assert_select "[data-testid=statement-cadence] [value=quarterly][aria-pressed=true]"
    assert_select "[data-testid=statement-cadence] [value=monthly][aria-pressed=false]"
  end

  test "choosing none takes the account off the monthly statements" do
    @account.update!(statement_cadence: "monthly")

    patch account_monthly_statement_url(@account), params: { account: { statement_cadence: "" } }

    assert_redirected_to account_url(@account, tab: "statements")
    assert_nil @account.reload.statement_cadence
    assert_not_includes Account.on_monthly_statements, @account
  end

  test "another family's account cannot be changed" do
    patch account_monthly_statement_url(accounts(:depository)), params: { account: { statement_cadence: "monthly" } }

    assert_response :not_found
    assert_nil accounts(:depository).reload.statement_cadence
  end

  test "on an account each quarter, last month ending no quarter shows not expected" do
    @account.update!(statement_cadence: "quarterly")

    travel_to Date.new(2026, 12, 9) do
      get account_url(@account, tab: "statements")
    end

    assert_select "[data-testid=statement-coverage] > div", text: /Nov 2026\s*Not expected/
    assert_select "[data-testid=statement-coverage] > div", text: /Sep 2026\s*Missing/
  end

  test "a statement with no text named by its quarter's last month and received day covers that whole quarter" do
    @account.update!(statement_cadence: "quarterly")

    travel_to Date.new(2026, 12, 9) do
      upload "2026-09_period_received-2026-10-07_cop-savings_extracto.pdf"
      get account_url(@account, tab: "statements")
    end

    statement = @account.account_statements.sole
    assert_equal [ Date.new(2026, 7, 1), Date.new(2026, 9, 30) ], [ statement.period_start_on, statement.period_end_on ]
    %w[Jul Aug Sep].each do |month|
      assert_select "[data-testid=statement-coverage] > div", text: /#{month} 2026\s*Covered/
    end
  end

  test "a statement with no text whose name gives two full dates takes them as its period" do
    sign_in card_family.user
    card = card_family.cop
    card.update!(statement_cadence: "monthly")

    upload "2026-10_period_2026-10-01_2026-10-29_rappicard-8998_extracto.pdf", account: card

    statement = card.account_statements.where(source_statement_id: nil).sole
    assert_equal [ Date.new(2026, 10, 1), Date.new(2026, 10, 29) ], [ statement.period_start_on, statement.period_end_on ]
  end

  test "a card statement uploaded on its COP side shows last month covered on its USD side" do
    sign_in card_family.user
    cop, usd = card_family.cop, card_family.usd
    [ cop, usd ].each { _1.update!(statement_cadence: "monthly") }

    travel_to Date.new(2026, 12, 9) do
      upload "2026-11_period_received-2026-12-03_bancolombia-mastercard_extracto.pdf", account: cop
      get account_url(usd, tab: "statements")
    end

    assert_select "[data-testid=statement-coverage] > div", text: /Nov 2026\s*Covered/
  end

  private
    def upload(filename, account: @account)
      post account_statements_url, params: {
        account_statement: {
          account_id: account.id,
          files: [ uploaded_file(filename:, content_type: "application/pdf", content: NO_TEXT_PDF) ]
        }
      }
      assert_redirected_to account_url(account, tab: "statements")
    end
end
