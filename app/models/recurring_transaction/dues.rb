# Each recurring series' amounts still to come from one date through another,
# in the series' own currency. A materialized occurrence speaks for its date:
# paid or skipped ones are gone, a partly paid one counts what remains, a
# snoozed one moves, an overdue one snoozed into the window included; an
# overdue one not snoozed is left out, as the balance cannot tell whether it
# was paid.
class RecurringTransaction::Dues
  Due = Data.define(:series, :due_on, :amount)

  attr_reader :series, :from, :through

  def initialize(series, from:, through:)
    @series = series.to_a
    @from = from
    @through = through
  end

  def to_a
    @to_a ||= series.flat_map { |one| dues_for(one) }
  end

  def for_series(one)
    by_series.fetch(one.id, [])
  end

  private
    def by_series
      @by_series ||= to_a.group_by { |due| due.series.id }
    end

    def dues_for(one)
      rows = occurrences_by_series.fetch(one.id, {}).dup
      dues = one.schedule.occurrence_pairs_between(from, through).map do |pair|
        occurrence = rows.delete(pair.original_due_on)
        occurrence ? occurrence_due(occurrence) : [ pair.due_on, one.amount.abs ]
      end
      dues += rows.values.map { |occurrence| occurrence_due(occurrence) }

      dues.compact.filter_map do |due_on, amount|
        Due.new(series: one, due_on: due_on, amount: amount) if due_on.between?(from, through)
      end
    end

    # What is left of an open occurrence. An income series' expected amount is
    # negative, as its series' is, while its payments are positive.
    def occurrence_due(occurrence)
      return unless occurrence.scheduled?

      remaining = occurrence.resolved_expected_amount.abs - occurrence.confirmed_allocated
      [ occurrence.effective_due_on, [ remaining, 0 ].max ]
    end

    # The occurrence rows of the window's months, and any earlier one still
    # open and snoozed into the window.
    def occurrences_by_series
      @occurrences_by_series ||= begin
        ids = series.map(&:id)
        rows = RecurringOccurrence.where(recurring_transaction_id: ids)
          .where(original_due_on: from.beginning_of_month..through)
          .or(RecurringOccurrence.where(recurring_transaction_id: ids).open_status
            .where("#{RecurringOccurrence::EFFECTIVE_DUE_ON_SQL} BETWEEN ? AND ?", from, through))
          .includes(:recurring_transaction)
          .to_a
        RecurringOccurrence.preload_confirmed_allocated(rows)
        rows.group_by(&:recurring_transaction_id).transform_values { |list| list.index_by(&:original_due_on) }
      end
    end
end
