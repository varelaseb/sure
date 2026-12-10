require "test_helper"

class AccountStatement::DueListTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @on = accounts(:depository)
    @off = accounts(:credit_card)
    @on.update!(monthly_statement: true)
    @family.update_statement_day(5)
  end

  test "lists last month for an account on the monthly statements from the statement day on" do
    list = AccountStatement::DueList.new(@family, as_of: Date.new(2026, 12, 5))

    assert_equal [ [ @on, Date.new(2026, 11, 1), Date.new(2026, 12, 5) ] ],
                 list.rows.map { |row| [ row.account, row.month, row.due_on ] }
  end

  test "lists nothing before the statement day and names the coming one" do
    list = AccountStatement::DueList.new(@family, as_of: Date.new(2026, 12, 4))

    assert_empty list.rows
    assert_equal Date.new(2026, 12, 5), list.coming_on
  end

  test "lists nothing without a statement day" do
    @family.update_statement_day(nil)

    assert_empty AccountStatement::DueList.new(@family, as_of: Date.new(2026, 12, 20)).rows
  end

  test "drops an account once a statement covering the month is in" do
    statement = AccountStatement.create_from_upload!(
      family: @family, account: @on,
      file: uploaded_file(filename: "nov.csv", content_type: "text/csv", content: "date,amount\n2026-11-03,1\n")
    )
    statement.update!(period_start_on: Date.new(2026, 10, 20), period_end_on: Date.new(2026, 11, 19))

    assert_empty AccountStatement::DueList.new(@family, as_of: Date.new(2026, 12, 10)).rows
  end

  test "a statement day past the month's end falls on its last day" do
    @family.update_statement_day(31)
    list = AccountStatement::DueList.new(@family, as_of: Date.new(2026, 11, 30))

    assert_equal Date.new(2026, 11, 30), list.rows.sole.due_on
  end

  test "refuses a day outside the month" do
    assert_not @family.update_statement_day(32)
    assert_equal 5, @family.statement_day
  end
end
