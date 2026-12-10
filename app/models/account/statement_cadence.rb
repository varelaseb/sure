# frozen_string_literal: true

# How often an account's bank issues a statement, which sets its statement
# periods: a calendar month each month, a calendar quarter each quarter. An
# account with no cadence is not on the monthly statements.
module Account::StatementCadence
  extend ActiveSupport::Concern

  QUARTER_MONTHS = 3

  included do
    enum :statement_cadence, { monthly: "monthly", quarterly: "quarterly" }, prefix: :statements, validate: { allow_nil: true }

    scope :on_monthly_statements, -> { where.not(statement_cadence: nil) }
  end

  # The statement period whose last month is month, or nil when no period
  # of this account's ends there.
  def statement_period_ending(month)
    return unless statement_cadence && (statements_monthly? || quarter_end?(month))

    statement_period_ending_in(month)
  end

  # The period of a statement this account's bank names by its last month.
  def statement_period_ending_in(month)
    last = month.to_date.end_of_month
    first = statements_quarterly? ? last.beginning_of_month.advance(months: 1 - QUARTER_MONTHS) : last.beginning_of_month
    first..last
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
      (month.month % QUARTER_MONTHS).zero?
    end
end
