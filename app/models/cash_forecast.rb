# The family's cash on hand at the end of each of the next twelve months, in
# the family currency: today's checking and savings balances, carried forward
# by the recurring income and bills due each month plus the family's other
# usual income and spending.
class CashForecast
  MONTHS = 12

  Month = Data.define(:index, :starts_on, :cash_at_start, :money_in, :money_out, :cash_at_end) do
    def short? = cash_at_end.negative?
  end

  attr_reader :family, :user, :today

  def initialize(family, user:, today: Date.current)
    @family = family
    @user = user
    @today = today
  end

  def available?
    cash_accounts.any?
  end

  def currency
    family.currency
  end

  def cash_on_hand
    Money.new(cash_today, currency)
  end

  def months
    @months ||= begin
      cash = cash_today
      MONTHS.times.map do |index|
        starts_on = today.beginning_of_month.advance(months: index)
        money_in = recurring_in(starts_on) + usual_in * month_share(starts_on)
        money_out = recurring_out(starts_on) + usual_out * month_share(starts_on)
        cash_at_end = cash + money_in - money_out
        month = Month.new(
          index: index,
          starts_on: starts_on,
          cash_at_start: Money.new(cash, currency),
          money_in: Money.new(money_in, currency),
          money_out: Money.new(money_out, currency),
          cash_at_end: Money.new(cash_at_end, currency)
        )
        cash = cash_at_end
        month
      end
    end
  end

  def lowest_month
    months.min_by { |month| month.cash_at_end.amount }
  end

  def first_short_month
    months.find(&:short?)
  end

  private
    # Checking and savings: Sure's bank accounts, every subtype.
    def cash_accounts
      @cash_accounts ||= family.accounts.visible.accessible_by(user).where(accountable_type: "Depository").to_a
    end

    def cash_account_ids
      @cash_account_ids ||= cash_accounts.map(&:id).to_set
    end

    def cash_today
      @cash_today ||= cash_accounts.sum { |account| convert(account.balance, account.currency) }
    end

    # The lookup the dashboard's net worth converts with (BalanceSheet::AccountTotals).
    def convert(amount, from)
      return amount.to_d if from == currency

      rate = rates[from]
      rate ? amount.to_d * rate : 0.to_d
    end

    def rates
      @rates ||= ExchangeRate.rates_for(
        cash_accounts.map(&:currency) + series.map(&:currency),
        to: currency, date: today
      )
    end

    def horizon_end
      today.beginning_of_month.advance(months: MONTHS - 1).end_of_month
    end

    # This month counts only the days left in it.
    def month_share(starts_on)
      return 1 unless starts_on == today.beginning_of_month

      (starts_on.end_of_month - today + 1).to_d / starts_on.end_of_month.day
    end

    # Recurring series that move cash: income landing in a cash account, and
    # outflows leaving one, transfers out of cash included, moves between the
    # family's own cash accounts excluded.
    def series
      @series ||= family.recurring_transactions.active
        .merge(RecurringTransaction.within_accounts(family.accounts.visible.accessible_by(user)))
        .includes(:recurrence_rules)
        .to_a
        .select { |series| moves_cash?(series) }
    end

    def moves_cash?(series)
      from_cash = series.account_id.nil? || cash_account_ids.include?(series.account_id)
      return false unless from_cash

      if series.amount.negative?
        series.destination_account_id.nil?
      else
        !cash_account_ids.include?(series.destination_account_id)
      end
    end

    def income_series = series.select { |series| series.amount.negative? }
    def outflow_series = series.select { |series| series.amount.positive? }

    def recurring_in(starts_on)
      due_by_month(income_series).fetch(starts_on, 0.to_d)
    end

    def recurring_out(starts_on)
      due_by_month(outflow_series).fetch(starts_on, 0.to_d)
    end

    # Each series' amounts still to come, by the first day of the month they
    # fall due in. A materialized occurrence speaks for its date: paid or
    # skipped ones are gone, a partly paid one counts what remains, a snoozed
    # one moves; an overdue one is left out, as the balance cannot tell
    # whether it was paid.
    def due_by_month(list)
      @due_by_month ||= {}
      @due_by_month[list.map(&:id)] ||= list.each_with_object(Hash.new(0.to_d)) do |series, totals|
        rows = occurrences_by_series.fetch(series.id, {})
        series.schedule.occurrence_pairs_between(today, horizon_end).each do |pair|
          occurrence = rows[pair.original_due_on]
          if occurrence
            next unless occurrence.scheduled?
            due_on = occurrence.effective_due_on
            amount = occurrence.remaining_amount
          else
            due_on = pair.due_on
            amount = series.amount.abs
          end
          next if due_on < today || due_on > horizon_end

          totals[due_on.beginning_of_month] += convert(amount, series.currency)
        end
      end
    end

    def occurrences_by_series
      @occurrences_by_series ||= begin
        rows = RecurringOccurrence.where(recurring_transaction_id: series.map(&:id))
          .where(original_due_on: today.beginning_of_month..horizon_end)
          .includes(:recurring_transaction)
          .to_a
        RecurringOccurrence.preload_confirmed_allocated(rows)
        rows.group_by(&:recurring_transaction_id).transform_values { |list| list.index_by(&:original_due_on) }
      end
    end

    # The typical month's income and spending beyond what the recurring series
    # already give.
    def usual_in
      @usual_in ||= [ income_statement.median_income.to_d - monthly(income_series), 0.to_d ].max
    end

    def usual_out
      @usual_out ||= [ income_statement.median_expense.to_d - monthly(outflow_series), 0.to_d ].max
    end

    def monthly(list)
      list.sum { |series| convert(series.monthly_equivalent_amount.amount.abs, series.currency) }
    end

    def income_statement
      @income_statement ||= family.income_statement(user: user)
    end
end
