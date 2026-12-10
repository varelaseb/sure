# frozen_string_literal: true

# The statements to upload: from the family's statement day on, the period
# that ended last month is ready to upload for each account on the monthly
# statements until a statement covering that period's last month is in Sure,
# mismatched or not. An account each quarter has a period ending only on a
# quarter's last month. The phone reminder, the API and the box's daily check
# all read these rows and keep no date of their own.
class AccountStatement::ToUpload
  # month is the period's last month.
  Row = Data.define(:account, :period, :ready_on) do
    def month = period.last.beginning_of_month
  end

  attr_reader :family, :as_of

  # accounts narrows the family's accounts, such as to those a user can see.
  def initialize(family, accounts: family.accounts, as_of: Date.current)
    @family = family
    @accounts = accounts
    @as_of = as_of.to_date
  end

  def rows
    @rows ||= ready_month ? rows_for(ready_month) : []
  end

  private
    def monthly_accounts
      @monthly_accounts ||= @accounts.visible.on_monthly_statements.alphabetically.to_a
    end

    # This month's statement day, on the month's last day when the month is shorter.
    def ready_on
      day = family.statement_day
      as_of.change(day: [ day, as_of.end_of_month.day ].min) if day
    end

    def ready_month
      as_of.prev_month.beginning_of_month if ready_on && as_of >= ready_on
    end

    def rows_for(month)
      periods = monthly_accounts.filter_map do |account|
        period = account.statement_period_ending(month)
        [ account, period ] if period
      end
      in_ids = AccountStatement.for_month(month).where(account_id: periods.map { |account, _| account.id }).distinct.pluck(:account_id)

      periods.reject { |account, _| account.id.in?(in_ids) }
        .map { |account, period| Row.new(account:, period:, ready_on:) }
    end
end
