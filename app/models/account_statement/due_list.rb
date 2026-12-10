# frozen_string_literal: true

# What monthly statements are due: from the family's statement day on, last
# month is due for each account on the monthly statements until a statement
# covering it is in Sure. The Statements page, an account's coverage and the
# API all read this one list.
class AccountStatement::DueList
  Row = Data.define(:account, :month, :due_on)

  attr_reader :family, :accounts, :as_of

  def initialize(family, accounts: family.accounts, as_of: Date.current)
    @family = family
    @accounts = accounts
    @as_of = as_of
  end

  def statement_day
    family.statement_day
  end

  # This month's statement day; one past the month's last day falls on it.
  def statement_on(date = as_of)
    return unless statement_day

    date.change(day: [ statement_day, date.end_of_month.day ].min)
  end

  def due_month
    on = statement_on
    on.prev_month.beginning_of_month if on && as_of >= on
  end

  # The statement day still ahead this month, when last month is not due yet.
  def coming_on
    on = statement_on
    on if on && as_of < on
  end

  def monthly_accounts
    @monthly_accounts ||= accounts.select(&:monthly_statement?)
  end

  def rows
    @rows ||= due_month ? rows_for(due_month) : []
  end

  def due_month_for(account)
    rows.find { |row| row.account.id == account.id }&.month
  end

  private
    def rows_for(month)
      covered_ids = AccountStatement.where(account_id: monthly_accounts.map(&:id))
        .where("period_start_on <= ? AND period_end_on >= ?", month.end_of_month, month)
        .distinct.pluck(:account_id)

      monthly_accounts.reject { |account| account.id.in?(covered_ids) }
        .sort_by(&:name)
        .map { |account| Row.new(account:, month:, due_on: statement_on) }
    end
end
