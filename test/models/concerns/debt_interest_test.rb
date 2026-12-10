require "test_helper"

class DebtInterestTest < ActiveSupport::TestCase
  setup do
    @loan = accounts(:loan).loan
    @card = accounts(:credit_card).credit_card
  end

  test "a yearly rate stated as APR gives its twelfth each month" do
    @card.assign_attributes(apr: 24, rate_stated_as: "apr")

    assert_equal BigDecimal("0.02"), @card.monthly_rate
  end

  test "a yearly rate stated as EA gives the monthly rate that compounds to it" do
    @loan.assign_attributes(interest_rate: BigDecimal("29.27"), rate_stated_as: "ea")

    monthly = @loan.monthly_rate
    assert_in_delta 0.0216, monthly.to_f, 0.0001
    assert_in_delta 1.2927, ((1 + monthly)**12).to_f, 1e-12
  end

  test "a zero EA rate gives a zero monthly rate" do
    @loan.assign_attributes(interest_rate: 0, rate_stated_as: "ea")

    assert_equal 0, @loan.monthly_rate
  end

  test "a month's interest is what is owed times the month's rate, rounded to the currency's smallest unit" do
    @card.assign_attributes(apr: 24, rate_stated_as: "apr")

    assert_equal Money.new(BigDecimal("24.69"), "USD"), @card.monthly_interest(Money.new(BigDecimal("1234.56"), "USD"))
  end

  test "an EA month's interest rounds to the currency's smallest unit" do
    @loan.account.update!(currency: "JPY")
    @loan.assign_attributes(interest_rate: BigDecimal("29.27"), rate_stated_as: "ea")

    expected = (BigDecimal("1000000") * @loan.monthly_rate).round(0)
    assert_equal Money.new(expected, "JPY"), @loan.monthly_interest(1_000_000)
    assert_equal 0, @loan.monthly_interest(1_000_000).amount.frac
  end

  test "a debt that owes nothing, or is in credit, has no interest" do
    @card.assign_attributes(apr: 24)

    assert_equal Money.new(0, "USD"), @card.monthly_interest(0)
    assert_equal Money.new(0, "USD"), @card.monthly_interest(-500)
  end

  test "no rate, no interest" do
    @card.assign_attributes(apr: nil)

    assert_nil @card.monthly_rate
    assert_nil @card.monthly_interest(100)
  end

  test "the next interest day is this month's when it has not passed, else next month's" do
    @card.interest_day = 15

    assert_equal Date.new(2026, 12, 15), @card.next_interest_date(as_of: Date.new(2026, 12, 15))
    assert_equal Date.new(2027, 1, 15), @card.next_interest_date(as_of: Date.new(2026, 12, 16))
  end

  test "an interest day past the month's end falls on its last day" do
    @loan.interest_day = 31

    assert_equal Date.new(2026, 11, 30), @loan.next_interest_date(as_of: Date.new(2026, 11, 2))
    assert_equal Date.new(2027, 2, 28), @loan.next_interest_date(as_of: Date.new(2027, 2, 1))
    assert_equal Date.new(2028, 2, 29), @loan.next_interest_date(as_of: Date.new(2028, 2, 1))
  end

  test "no interest day, no next interest day" do
    assert_nil @card.next_interest_date(as_of: Date.new(2026, 12, 1))
  end

  test "how interest is paid needs a rate and an interest day" do
    @card.assign_attributes(apr: nil, interest_day: nil, interest_paid: "monthly")

    assert_not @card.valid?
    assert @card.errors.of_kind?(:apr, :blank)
    assert @card.errors.of_kind?(:interest_day, :blank)

    @card.assign_attributes(apr: 24, interest_day: 12)
    assert @card.valid?
    assert @card.interest_settings?
  end

  test "unknown bases and ways of paying are rejected, and a blank way of paying is none" do
    @loan.assign_attributes(rate_stated_as: "nominal", interest_paid: "sometimes", interest_day: 32)

    assert_not @loan.valid?
    assert @loan.errors.of_kind?(:rate_stated_as, :inclusion)
    assert @loan.errors.of_kind?(:interest_paid, :inclusion)
    assert @loan.errors.of_kind?(:interest_day, :less_than_or_equal_to)

    @loan.interest_paid = ""
    assert_nil @loan.interest_paid
    assert_not @loan.interest_settings?
  end

  test "saving how or when interest falls due records when, and clearing it clears that" do
    saved = Time.zone.local(2026, 10, 3, 9)
    travel_to(saved) { @loan.update!(interest_rate: 24, interest_day: 10, interest_paid: "added") }
    assert_equal saved, @loan.interest_settings_saved_at

    travel_to(saved + 1.day) { @loan.update!(interest_rate: 30) }
    assert_equal saved, @loan.interest_settings_saved_at

    travel_to(saved + 2.days) { @loan.update!(interest_day: 12) }
    assert_equal saved + 2.days, @loan.interest_settings_saved_at

    @loan.update!(interest_paid: nil)
    assert_nil @loan.interest_settings_saved_at
  end

  test "interest days run from the day the settings were saved, on the family's calendar" do
    @loan.account.family.update!(timezone: "America/Bogota")
    # 03:00 UTC on the 10th is still the 9th in Bogota.
    travel_to(Time.utc(2026, 10, 10, 3)) { @loan.update!(interest_rate: 24, interest_day: 9, interest_paid: "added") }

    assert_equal Date.new(2026, 10, 9), @loan.interest_starts_on
    assert_equal [ Date.new(2026, 10, 9), Date.new(2026, 11, 9) ], @loan.interest_dates_through(Date.new(2026, 11, 30))
  end

  test "an APR loan's schedule rate is unchanged" do
    @loan.assign_attributes(interest_rate: BigDecimal("3.5"), rate_stated_as: "apr")

    assert_equal BigDecimal("3.5"), @loan.nominal_yearly_rate
  end

  test "an EA loan's schedule charges each month the interest its rate gives" do
    @loan.update!(interest_rate: BigDecimal("29.27"), rate_stated_as: "ea", term_months: 12,
                  start_date: Date.new(2026, 1, 1))
    @loan.reload

    first = @loan.amortization_schedule.payments.first
    assert_equal @loan.monthly_interest(@loan.original_balance), first.interest
  end

  test "an EA variable loan's rate changes reach the schedule as their monthly rate" do
    @loan.update!(interest_rate: 10, rate_stated_as: "ea", rate_type: "variable", start_date: Date.new(2024, 1, 1),
                  variable_rate_schedule: { "2025-01-01" => "20" })
    resolver = Loan::RateResolver.for(@loan.reload)

    assert_equal BigDecimal("20"), @loan.current_variable_rate(Date.new(2025, 6, 1))
    # 20% EA compounds to 1.5309% a month, a nominal 18.3714% a year.
    assert_in_delta 18.3713645997, resolver.accrual_rate_for(Date.new(2025, 6, 1)), 1e-9
    events = resolver.re_amortisation_events(Date.new(2024, 1, 1), Date.new(2026, 1, 1))
    assert_equal [ Date.new(2025, 1, 1) ], events.map { |event| event[:date] }
    assert_in_delta 18.3713645997, events.first[:rate], 1e-9
  end

  test "a card's estimated interest uses the same monthly rate" do
    account = accounts(:credit_card)
    account.credit_card.update!(statement_close_day: 10, due_day: 26, apr: BigDecimal("29.27"), rate_stated_as: "ea")

    travel_to Date.new(2026, 10, 16) do
      account.entries.create!(name: "Cycle charge", date: Date.new(2026, 9, 20), amount: 1200, currency: "USD",
                              entryable: Transaction.new)
      Balance::Materializer.new(account, strategy: :forward).materialize_balances

      card = account.reload.credit_card
      summary = card.statement_summary(as_of: Date.current, viewer: users(:family_admin))

      # 29.27% EA compounds to 2.1625% a month: 1,200 owed accrues 25.95.
      assert_equal Money.new(BigDecimal("25.95"), "USD"), summary.estimated_interest
      assert_in_delta 2.1624922702, summary.monthly_rate, 1e-9
    end
  end
end
