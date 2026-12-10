require "test_helper"

class DebtInterest::BillTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:credit_card)
    @card = @account.credit_card
    travel_to Date.new(2026, 12, 9)
  end

  teardown { travel_back }

  test "paying interest each month makes a monthly Interest bill of the balance times the month's rate, paid from cash" do
    pay_monthly(apr: 24, interest_day: 15)

    bill = live_bill
    assert bill.active?
    assert bill.typed_bill?
    assert_equal "Credit Card interest", bill.name
    assert_equal BigDecimal("20"), bill.amount
    assert_equal "USD", bill.currency
    assert_equal 15, bill.expected_day_of_month
    assert_equal Date.new(2026, 12, 15), bill.next_expected_date
    assert_equal "monthly", RecurringTransaction::FrequencyPreset.detect(bill).key
    assert_nil bill.account_id
    assert_nil bill.destination_account_id
    assert_equal @account.family, bill.family
  end

  test "the bill never moves the debt's balance" do
    assert_no_difference -> { @account.entries.count } do
      pay_monthly(apr: 24, interest_day: 15)
    end

    assert_equal BigDecimal("1000"), @account.reload.balance
  end

  test "an EA rate gives the bill the month's rate it compounds from" do
    @card.update!(apr: BigDecimal("29.27"), rate_stated_as: "ea", interest_day: 15, interest_paid: "monthly")

    # 29.27% EA compounds to 2.1625% a month.
    assert_equal BigDecimal("21.62"), live_bill.amount
  end

  test "a new balance reaches the bill once the account's sync completes" do
    pay_monthly(apr: 24, interest_day: 15)

    @account.update!(balance: 600)
    assert_equal BigDecimal("20"), live_bill.amount

    Account::Syncer.new(@account).perform_post_sync
    assert_equal BigDecimal("12"), live_bill.amount
  end

  test "a new rate reaches the bill" do
    pay_monthly(apr: 24, interest_day: 15)

    assert_no_difference -> { RecurringTransaction.count } do
      @card.update!(apr: 12)
    end
    assert_equal BigDecimal("10"), live_bill.amount
  end

  test "the bill falls due on the family's calendar" do
    @account.family.update!(timezone: "America/New_York")

    travel_to Time.utc(2026, 12, 16, 3) do
      pay_monthly(apr: 24, interest_day: 15)
    end

    assert_equal Date.new(2026, 12, 15), live_bill.next_expected_date
  end

  test "the bill is named in the family's language" do
    @account.family.update!(locale: "fr")

    I18n.with_locale(:en) do
      I18n.backend.store_translations(:fr, debt_interest: { bill: { name: "Intérêts %{debt}" } })
      pay_monthly(apr: 24, interest_day: 15)
    end

    assert_equal "Intérêts Credit Card", live_bill.name
  ensure
    I18n.reload!
  end

  test "a new interest day moves the bill" do
    pay_monthly(apr: 24, interest_day: 15)

    @card.update!(interest_day: 31)

    bill = live_bill
    assert_equal 31, bill.expected_day_of_month
    assert_equal Date.new(2026, 12, 31), bill.next_expected_date
  end

  test "the bill ends once interest is no longer paid each month" do
    pay_monthly(apr: 24, interest_day: 15)
    bill = live_bill

    @card.update!(interest_paid: "bank")

    assert bill.reload.ended?
    assert_nil live_bill
  end

  test "a debt that owes nothing has no bill, and gets one once it owes again" do
    pay_monthly(apr: 24, interest_day: 15)
    first = live_bill

    @account.update!(balance: 0)
    Account::Syncer.new(@account).perform_post_sync
    assert first.reload.ended?
    assert_nil live_bill

    @account.update!(balance: 500)
    Account::Syncer.new(@account).perform_post_sync
    assert_equal BigDecimal("10"), live_bill.amount
  end

  test "interest paid another way makes no bill" do
    assert_no_difference -> { RecurringTransaction.count } do
      @card.update!(apr: 24, interest_day: 15, interest_paid: "added")
      Account::Syncer.new(@account).perform_post_sync
    end
  end

  test "the bill shows only where the debt does" do
    pay_monthly(apr: 24, interest_day: 15)
    family = @account.family

    assert_includes family.recurring_transactions.within_accounts(family.accounts), live_bill
    assert_not_includes family.recurring_transactions.within_accounts(family.accounts.where.not(id: @account.id)), live_bill
  end

  private
    def pay_monthly(**settings)
      @card.update!(**settings, rate_stated_as: "apr", interest_paid: "monthly")
    end

    def live_bill
      RecurringTransaction.where.not(status: "ended").find_by(debt_account: @account)
    end
end
