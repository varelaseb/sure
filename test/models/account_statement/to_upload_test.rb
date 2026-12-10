require "test_helper"

class AccountStatement::ToUploadTest < ActiveSupport::TestCase
  setup do
    @family = families(:statements_family)
    @account = accounts(:cop_savings)
    @account.update!(statement_cadence: "monthly")
    @family.update!(statement_day: 5)
    @november = Date.new(2026, 11, 1)
  end

  test "names last month for an account on the monthly statements from the statement day on" do
    rows = to_upload(as_of: Date.new(2026, 12, 9)).rows

    assert_equal [ [ @account, @november, Date.new(2026, 12, 5) ] ], rows.map { |row| [ row.account, row.month, row.ready_on ] }
  end

  test "names nothing before the statement day" do
    assert_empty to_upload(as_of: Date.new(2026, 12, 4)).rows
  end

  test "names nothing without a statement day" do
    @family.update!(statement_day: nil)

    assert_empty to_upload(as_of: Date.new(2026, 12, 20)).rows
  end

  test "names only accounts on the monthly statements" do
    @account.update!(statement_cadence: nil)
    @family.accounts.create!(name: "COP Card", balance: 0, currency: "COP", accountable: CreditCard.new)

    assert_empty to_upload(as_of: Date.new(2026, 12, 9)).rows
  end

  test "a statement day past the month's end falls on its last day" do
    @family.update!(statement_day: 31)

    assert_empty to_upload(as_of: Date.new(2026, 11, 29)).rows
    assert_equal Date.new(2026, 11, 30), to_upload(as_of: Date.new(2026, 11, 30)).rows.sole.ready_on
  end

  test "drops an account once a statement covering the month is in" do
    upload_statement(period_start_on: Date.new(2026, 10, 20), period_end_on: Date.new(2026, 11, 19))

    assert_empty to_upload(as_of: Date.new(2026, 12, 9)).rows
  end

  test "a statement in that disagrees with the balances still counts as in" do
    upload_statement(period_start_on: @november, period_end_on: @november.end_of_month, closing_balance: 120)
    @account.balances.create!(date: @november.end_of_month, balance: 100, currency: "COP",
                              start_cash_balance: 100, cash_inflows: 0, cash_outflows: 0)

    travel_to Date.new(2026, 12, 9) do
      november = AccountStatement::Coverage.new(@account, start_month: @november, end_month: @november).months.sole
      assert november.mismatched?
    end
    assert_empty to_upload(as_of: Date.new(2026, 12, 9)).rows
  end

  test "names an account each quarter with the whole quarter that ended last month" do
    @account.update!(statement_cadence: "quarterly")

    row = to_upload(as_of: Date.new(2026, 10, 9)).rows.sole

    assert_equal Date.new(2026, 7, 1)..Date.new(2026, 9, 30), row.period
    assert_equal Date.new(2026, 9, 1), row.month
    assert_equal Date.new(2026, 10, 5), row.ready_on
  end

  test "names no statement for an account each quarter when last month ends no quarter" do
    @account.update!(statement_cadence: "quarterly")

    assert_empty to_upload(as_of: Date.new(2026, 12, 9)).rows
  end

  test "a statement covering the quarter's last month takes the account off" do
    @account.update!(statement_cadence: "quarterly")
    upload_statement(period_start_on: Date.new(2026, 7, 1), period_end_on: Date.new(2026, 9, 30))

    assert_empty to_upload(as_of: Date.new(2026, 10, 9)).rows
  end

  test "rejects a statement day outside a month" do
    assert_not @family.update(statement_day: 32)
    assert_not @family.update(statement_day: 0)
  end

  private
    def to_upload(as_of:)
      AccountStatement::ToUpload.new(@family, as_of:)
    end

    def upload_statement(period_start_on:, period_end_on:, closing_balance: nil)
      statement = AccountStatement.create_from_upload!(
        family: @family, account: @account,
        file: uploaded_file(filename: "statement-#{period_end_on}.csv", content_type: "text/csv",
                            content: "date,amount\n#{period_start_on},1\n#{period_end_on},2\n")
      )
      statement.update!(period_start_on:, period_end_on:, closing_balance:)
    end
end
