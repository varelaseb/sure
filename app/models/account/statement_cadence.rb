# frozen_string_literal: true

# How often an account's bank issues a statement, which sets its statement
# periods: a calendar month each month, a calendar quarter each quarter. An
# account with no cadence is not on the monthly statements.
module Account::StatementCadence
  extend ActiveSupport::Concern

  included do
    enum :statement_cadence, { monthly: "monthly", quarterly: "quarterly" }, prefix: :statements, validate: { allow_nil: true }

    scope :on_monthly_statements, -> { where.not(statement_cadence: nil) }

    after_update :follow_statement_periods, if: :saved_change_to_statement_cadence?
  end

  # The statement period whose last month is month, or nil when no period
  # of this account's ends there.
  def statement_period_ending(month)
    return unless statement_cadence && (statements_monthly? || quarter_end?(month))

    statement_period_holding(month)
  end

  # The period of this account's statements that holds month: its calendar
  # quarter each quarter, else the month.
  def statement_period_holding(month)
    statements_quarterly? ? month.to_date.all_quarter : month.to_date.all_month
  end

  # The last month of the latest period ended by the end of the month before
  # as_of: last month each month, the last quarter's end each quarter.
  def last_ended_statement_month(as_of = Date.current)
    month = as_of.to_date.prev_month.beginning_of_month
    month = month.prev_month until !statements_quarterly? || quarter_end?(month)
    month
  end

  private
    def quarter_end?(month)
      month.to_date.end_of_month == month.to_date.end_of_quarter
    end

    # A period the file name gave, unedited, follows the new cadence.
    def follow_statement_periods
      account_statements.where(source_statement_id: nil).find_each(&:follow_filename_period!)
    end
end
