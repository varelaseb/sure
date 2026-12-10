require "test_helper"
require Rails.root.join("test/support/cash_forecast_families").to_s

class CashForecastTest < ActiveSupport::TestCase
  include CashForecastFamilies

  MARKET_COP_TO_CAD = BigDecimal("0.00033")

  # acceptance-twelve-months
  test "forecasts this month and the eleven after it from today's checking and savings" do
    forecast = forecast_for(:forecast)
    months = forecast.months

    assert_equal 12, months.size
    assert_equal Date.current.beginning_of_month, months.first.starts_on
    assert_equal Date.current.beginning_of_month.advance(months: 11), months.last.starts_on
    assert_equal Money.new(5000, "USD"), months.first.cash_at_start

    months.drop(1).each do |month|
      assert_equal Money.new(4000, "USD"), month.money_in, month.starts_on
      assert_equal Money.new(1700, "USD"), month.money_out, month.starts_on
    end

    months.each_cons(2) do |before, after|
      assert_equal before.cash_at_start + before.money_in - before.money_out, before.cash_at_end
      assert_equal before.cash_at_end, after.cash_at_start
    end
  end

  # acceptance-yearly-bill
  test "the month a yearly bill is due has more money out than the months beside it" do
    months = forecast_for(:forecast_yearly).months

    assert_equal Money.new(6000, "USD"), months[3].money_out
    assert_operator months[3].money_out, :>, months[2].money_out
    assert_operator months[3].money_out, :>, months[4].money_out
  end

  # acceptance-not-cash
  test "credit cards and investments are not cash" do
    forecast = forecast_for(:forecast_not_cash)

    assert_equal Money.new(2500, "USD"), forecast.months.first.cash_at_start
  end

  # acceptance-cop, cash-convert
  test "cash in another currency converts at the rate the dashboard's net worth uses" do
    store_market_cop_to_cad
    built = forecast_family(:forecast_cop)
    family, user = built.family, built.user
    forecast = CashForecast.new(family, user: user)

    expected = 1000 + 4_000_000 * sure_cop_to_cad
    assert_equal Money.new(expected, "CAD"), forecast.months.first.cash_at_start
    assert_equal family.balance_sheet(user: user).net_worth, forecast.cash_on_hand.amount
  end

  # acceptance-forecast-market
  test "on Market, cash and credit in another currency convert at the day's market rate" do
    store_market_cop_to_cad
    forecast = forecast_for(:forecast_cop_market)

    assert_equal Money.new(1000 + 4_000_000 * MARKET_COP_TO_CAD, "CAD"), forecast.months.first.cash_at_start
    assert_equal Money.new(2_000_000 * MARKET_COP_TO_CAD, "CAD"), forecast.credit
  end

  test "a bill in another currency converts at Sure's rate" do
    store_market_cop_to_cad
    built = forecast_family(:forecast_cop)
    built.family.recurring_transactions.create!(
      name: "Arriendo", account: built.accounts[:savings], amount: 1_000_000, currency: "COP",
      expected_day_of_month: 15, last_occurrence_date: Date.current, next_expected_date: Date.current,
      status: "active", manual: true
    )

    month = forecast_for(:forecast_cop).months[1]

    assert_equal Money.new(1_000_000 * sure_cop_to_cad, "CAD"), month.money_out
  end

  # acceptance-short
  test "months below zero are short while the card's available credit covers them" do
    months = forecast_for(:forecast_short).months
    first_short = months.index(&:short?)

    assert first_short, "expected the cash to run out within the year"
    assert months.take(first_short).none? { |month| month.cash_at_end.negative? }
    months.drop(first_short).each do |month|
      assert month.short?, month.starts_on
      assert_not month.out_of_credit?, month.starts_on
    end
  end

  # acceptance-out-of-credit
  test "months below zero by more than the card's available credit are out of credit" do
    months = forecast_for(:forecast_out_of_credit).months
    credit = forecast_family(:forecast_out_of_credit).accounts[:card].accountable.available_credit

    assert months.any?(&:short?)
    assert months.any?(&:out_of_credit?)
    assert_operator months.index(&:short?), :<, months.index(&:out_of_credit?)

    months.select { |month| month.cash_at_end.negative? }.each do |month|
      if -month.cash_at_end.amount > credit
        assert month.out_of_credit?, month.starts_on
        assert_not month.short?, month.starts_on
      else
        assert month.short?, month.starts_on
      end
    end
    first_out = months.index(&:out_of_credit?)
    assert months.drop(first_out).all?(&:out_of_credit?)
  end

  # acceptance-credit-line, month-credit
  test "a line of credit's available credit is credit to fall back on" do
    forecast = forecast_for(:forecast_credit_line)

    assert_equal Money.new(6000, "USD"), forecast.credit
    assert forecast.months.any?(&:short?)
    assert forecast.months.none?(&:out_of_credit?)
  end

  test "a loan that is no line of credit, and credit with none recorded, add nothing" do
    built = forecast_family(:forecast_credit_line)
    built.accounts[:loan].accountable.update!(available_credit: nil)
    built.family.accounts.create!(name: "Car loan", balance: 9000, currency: "USD", owner: built.user,
                                  accountable: Loan.new(available_credit: 4000))

    assert_equal Money.new(0, "USD"), forecast_for(:forecast_credit_line).credit
  end

  # acceptance-no-cash
  test "is not available without a checking or savings account" do
    assert_not forecast_for(:forecast_no_cash).available?
    assert forecast_for(:forecast).available?
  end

  test "counts only the accounts the user can see" do
    built = forecast_family(:forecast)
    member = built.family.users.create!(email: "forecast-member@example.com", first_name: "Max", role: "member",
                                        password: user_password_test, onboarded_at: Time.current)
    built.family.accounts.create!(name: "Member's savings", balance: 7000, currency: "USD", owner: member,
                                  accountable: Depository.new)
    built.accounts[:savings].update!(status: "pending_deletion")

    assert_equal Money.new(3000, "USD"), forecast_for(:forecast).cash_on_hand
  end

  # month-current
  test "this month counts only what is still to come" do
    travel_to Date.new(2026, 11, 20) do
      IncomeStatement.any_instance.stubs(:median_income).returns(4000)
      IncomeStatement.any_instance.stubs(:median_expense).returns(3700)

      this_month, next_month = forecast_for(:forecast).months.first(2)

      # Salary on the 25th is still to come; rent on the 1st and utilities on
      # the 15th are past. Usual spending beyond the bills, 2000 a month, for
      # the 11 of November's 30 days left.
      assert_equal Money.new(4000, "USD"), this_month.money_in
      assert_in_delta 2000 * 11 / 30.0, this_month.money_out.amount, 0.01
      assert_equal Money.new(4000, "USD"), next_month.money_in
      assert_equal Money.new(1700 + 2000, "USD"), next_month.money_out
    end
  end

  # month-overdue
  test "an overdue bill is left out unless snoozed into the year, and a paid one is gone" do
    travel_to Date.new(2026, 11, 20) do
      occur(:utilities, on: Date.new(2026, 11, 15))
      occur(:rent, on: Date.new(2026, 11, 1), snoozed_until: Date.new(2026, 11, 27))
      occur(:salary, on: Date.new(2026, 11, 25), status: "paid", closed_at: Time.current)

      this_month = forecast_for(:forecast).months.first

      assert_equal Money.new(1500, "USD"), this_month.money_out
      assert_equal Money.new(0, "USD"), this_month.money_in
    end
  end

  test "an open income occurrence counts what is still to come of it" do
    travel_to Date.new(2026, 11, 20) do
      occur(:salary, on: Date.new(2026, 11, 25))

      assert_equal Money.new(4000, "USD"), forecast_for(:forecast).months.first.money_in
    end
  end

  # month-transfers
  test "moves between the family's own cash accounts are not counted, a payment out of cash is" do
    built = forecast_family(:forecast)
    card = built.family.accounts.create!(name: "Card", balance: 0, currency: "USD", owner: built.user,
                                         accountable: CreditCard.new)
    before = forecast_for(:forecast).months[1].money_out

    monthly_transfer("To savings", built.accounts[:savings])
    assert_equal before, forecast_for(:forecast).months[1].money_out

    monthly_transfer("Card payment", card)
    assert_equal before + Money.new(300, "USD"), forecast_for(:forecast).months[1].money_out
  end

  # month-out
  test "a bill paying a debt out of cash is money out in its month" do
    built = forecast_family(:forecast)
    tax_debt = built.family.accounts.create!(name: "Tax debt", balance: 1800, currency: "USD", owner: built.user,
                                             accountable: OtherLiability.new)
    before = forecast_for(:forecast).months[1].money_out

    monthly_transfer("Tax instalment", tax_debt)

    assert_equal before + Money.new(300, "USD"), forecast_for(:forecast).months[1].money_out
  end

  # month-out, docs/specs/debt-interest.spec.html: a debt's monthly Interest bill is paid from cash
  test "a debt's Interest bill is money out in its month" do
    built = forecast_family(:forecast)
    before = forecast_for(:forecast).months[1].money_out

    card = built.family.accounts.create!(name: "Card", balance: 1000, currency: "USD", owner: built.user,
                                         accountable: CreditCard.new)
    card.credit_card.update!(apr: 24, rate_stated_as: "apr", interest_day: 15, interest_paid: "monthly")
    bill = RecurringTransaction.find_by!(debt_account: card)
    assert_nil bill.account_id
    assert_nil bill.destination_account_id

    assert_equal before + Money.new(20, "USD"), forecast_for(:forecast).months[1].money_out
  end

  private
    def store_market_cop_to_cad
      ExchangeRate.create!(from_currency: "COP", to_currency: "CAD", date: Date.current, rate: MARKET_COP_TO_CAD)
    end

    # docs/specs/currency-conversion.spec.html#formula-rule: between CAD and COP, market divided by 1.1
    def sure_cop_to_cad
      MARKET_COP_TO_CAD / BigDecimal("1.1")
    end

    def monthly_transfer(name, destination)
      built = forecast_family(:forecast)
      built.family.recurring_transactions.create!(
        name: name, account: built.accounts[:checking], destination_account: destination,
        amount: 300, currency: "USD", expected_day_of_month: 5,
        last_occurrence_date: Date.current, next_expected_date: Date.current, status: "active", manual: true
      )
    end

    def occur(series_name, on:, **attrs)
      series = forecast_family(:forecast).series.fetch(series_name)
      series.recurring_occurrences.find_or_initialize_by(original_due_on: on)
            .update!(family: series.family, currency: series.currency, due_on: on, **attrs)
    end
end
