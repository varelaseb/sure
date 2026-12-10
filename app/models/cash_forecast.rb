# The family's cash on hand at the end of each of the next twelve months, in
# the family currency: today's checking and savings balances, carried forward
# by the recurring income and bills due each month plus the family's other
# usual income and spending. Every converted amount, credit included, is at
# the user's primary value alone (docs/specs/currency-conversion.spec.html#primary-shows-worked).
class CashForecast
  MONTHS = 12

  # Below zero, a month is short while the family's credit to fall back on
  # covers it, and out of credit once it does not.
  Month = Data.define(:index, :starts_on, :cash_at_start, :money_in, :money_out, :cash_at_end, :credit) do
    def below_zero? = cash_at_end.negative?
    def out_of_credit? = -cash_at_end.amount > credit.amount
    def short? = below_zero? && !out_of_credit?
  end

  attr_reader :family, :user, :today

  def initialize(family, user:, today: Date.current)
    @family = family
    @user = user
    @today = today
  end

  def value
    user.primary_value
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

  # Today's available credit of every visible credit card and line of credit;
  # one with none recorded adds nothing.
  def credit
    Money.new(credit_today, currency)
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
          cash_at_end: Money.new(cash_at_end, currency),
          credit: credit
        )
        cash = cash_at_end
        month
      end
    end
  end

  # The goals finishing in the forecast's months (CashForecast::Milestones).
  def milestones
    @milestones ||= CashForecast::Milestones.new(
      family, from: months.first.starts_on, through: months.last.starts_on, currency: currency, today: today
    )
  end

  def lowest_month
    months.min_by { |month| month.cash_at_end.amount }
  end

  def first_short_month
    months.find(&:short?)
  end

  def first_out_of_credit_month
    months.find(&:out_of_credit?)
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
      @cash_today ||= cash_accounts.sum { |account| convert(account.balance_at(value), account.currency) }
    end

    # Credit cards and lines of credit, the accounts that record available credit.
    def credit_accounts
      @credit_accounts ||= family.accounts.visible.accessible_by(user)
        .where(accountable_type: %w[CreditCard Loan])
        .includes(:accountable)
        .select { |account| account.accountable_type == "CreditCard" || account.accountable.line_of_credit? }
    end

    def credit_today
      @credit_today ||= credit_accounts.sum(0.to_d) do |account|
        available = account.accountable.available_credit
        available ? convert(available, account.currency) : 0.to_d
      end
    end

    # The lookup the dashboard's net worth converts with (BalanceSheet::AccountTotals).
    def convert(amount, from)
      return amount.to_d if from == currency

      rate = rates[from]
      rate ? amount.to_d * rate : 0.to_d
    end

    def rates
      @rates ||= ExchangeRate.rates_for(
        (cash_accounts + credit_accounts).map(&:currency) + series.map(&:currency),
        to: currency, date: today, value: value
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

    # Each series' amounts still to come (RecurringTransaction::Dues), by the
    # first day of the month they fall due in.
    def due_by_month(list)
      @due_by_month ||= {}
      @due_by_month[list.map(&:id)] ||= list.each_with_object(Hash.new(0.to_d)) do |series, totals|
        dues.for_series(series).each do |due|
          totals[due.due_on.beginning_of_month] += convert(due.amount, series.currency)
        end
      end
    end

    def dues
      @dues ||= RecurringTransaction::Dues.new(series, from: today, through: horizon_end)
    end

    # The typical month's income and spending beyond what the recurring series
    # already give.
    def usual_in
      @usual_in ||= [ income_statement.median_income(value: value).to_d - monthly(income_series), 0.to_d ].max
    end

    def usual_out
      @usual_out ||= [ income_statement.median_expense(value: value).to_d - monthly(outflow_series), 0.to_d ].max
    end

    def monthly(list)
      list.sum { |series| convert(series.monthly_equivalent_amount.amount.abs, series.currency) }
    end

    def income_statement
      @income_statement ||= family.income_statement(user: user)
    end
end
