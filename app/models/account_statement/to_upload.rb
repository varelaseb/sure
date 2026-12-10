# frozen_string_literal: true

# The statements to upload: from the family's statement day on, last month's
# statement is ready to upload for each account on the monthly statements
# until a statement covering that month is in Sure. The phone reminder, the
# API and the box's daily check all read this one list.
class AccountStatement::ToUpload
  Row = Data.define(:account, :month, :ready_on)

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

  def ready_month
    on = statement_on
    on.prev_month.beginning_of_month if on && as_of >= on
  end

  def monthly_accounts
    @monthly_accounts ||= accounts.select(&:monthly_statement?)
  end

  def rows
    @rows ||= ready_month ? rows_for(ready_month) : []
  end

  private
    def rows_for(month)
      covered_ids = AccountStatement.where(account_id: monthly_accounts.map(&:id))
        .where("period_start_on <= ? AND period_end_on >= ?", month.end_of_month, month)
        .distinct.pluck(:account_id)

      monthly_accounts.reject { |account| account.id.in?(covered_ids) }
        .sort_by(&:name)
        .map { |account| Row.new(account:, month:, ready_on: statement_on) }
    end
end
