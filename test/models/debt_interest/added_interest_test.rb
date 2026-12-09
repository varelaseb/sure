require "test_helper"

class DebtInterest::AddedInterestTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:loan)
    @loan = @account.loan
  end

  test "adds one Interest transaction dated the interest day, of what was owed that day times the month's rate" do
    set_up(currency: "CAD", rate: 24, stated_as: "apr", day: 10, saved_on: Date.new(2026, 10, 1), owed: 1000)

    entries = add_due(as_of: Date.new(2026, 10, 12))

    assert_equal 1, entries.size
    entry = entries.first
    assert_equal Date.new(2026, 10, 10), entry.date
    assert_equal BigDecimal("20"), entry.amount
    assert_equal "CAD", entry.currency
    assert_equal "Interest", entry.name
    assert entry.transaction?
  end

  test "the loan's balance grows by the interest it adds" do
    set_up(currency: "CAD", rate: 24, stated_as: "apr", day: 10, saved_on: Date.new(2026, 10, 1), owed: 1000)

    add_due(as_of: Date.new(2026, 10, 12))
    materialize

    assert_equal BigDecimal("1020"), @account.reload.balance
  end

  test "an EA rate adds what was owed times the month's rate that EA gives" do
    set_up(currency: "COP", rate: BigDecimal("29.27"), stated_as: "ea", day: 5, saved_on: Date.new(2026, 10, 1),
           owed: 10_000_000)

    entries = add_due(as_of: Date.new(2026, 10, 5))

    assert_equal 1, entries.size
    assert_equal @loan.monthly_interest(10_000_000).amount, entries.first.amount
    assert_in_delta 10_000_000 * 0.0216, entries.first.amount.to_f, 1_000
  end

  test "an interest day past the month's end is dated the month's last day" do
    set_up(currency: "CAD", rate: 24, stated_as: "apr", day: 31, saved_on: Date.new(2026, 11, 1), owed: 1000)

    entries = add_due(as_of: Date.new(2026, 11, 30))

    assert_equal [ Date.new(2026, 11, 30) ], entries.map(&:date)
  end

  test "nothing owed, or a credit, adds no interest" do
    set_up(currency: "CAD", rate: 24, stated_as: "apr", day: 10, saved_on: Date.new(2026, 10, 1), owed: 0)
    assert_empty add_due(as_of: Date.new(2026, 10, 20))

    set_up(currency: "CAD", rate: 24, stated_as: "apr", day: 10, saved_on: Date.new(2026, 10, 1), owed: -50)
    assert_empty add_due(as_of: Date.new(2026, 10, 20))
    assert_equal 0, interest_entries.count
  end

  test "a day missed is added once, still dated the interest day, however often it runs" do
    set_up(currency: "COP", rate: 24, stated_as: "apr", day: 10, saved_on: Date.new(2026, 10, 1), owed: 1000)

    assert_empty add_due(as_of: Date.new(2026, 10, 9))
    assert_equal 1, add_due(as_of: Date.new(2026, 10, 15)).size
    assert_empty add_due(as_of: Date.new(2026, 10, 16))

    assert_equal [ Date.new(2026, 10, 10) ], interest_entries.pluck(:date)
  end

  test "a run racing another adds the month once" do
    set_up(currency: "CAD", rate: 24, stated_as: "apr", day: 10, saved_on: Date.new(2026, 10, 1), owed: 1000)
    add_due(as_of: Date.new(2026, 10, 10))

    # The other run read the debt before this one marked the month added.
    @loan.update_column(:interest_added_through, nil)

    assert_empty add_due(as_of: Date.new(2026, 10, 10))
    assert_equal 1, interest_entries.count
  end

  test "an Interest transaction the user deletes is not added again" do
    set_up(currency: "CAD", rate: 24, stated_as: "apr", day: 10, saved_on: Date.new(2026, 10, 1), owed: 1000)
    assert_equal [ Date.new(2026, 10, 10), Date.new(2026, 11, 10) ], add_due(as_of: Date.new(2026, 11, 12)).map(&:date)

    interest_entries.find_by(date: Date.new(2026, 10, 10)).destroy!

    assert_empty add_due(as_of: Date.new(2026, 11, 12))
    assert_empty add_due(as_of: Date.new(2026, 11, 30))
    assert_equal [ Date.new(2026, 11, 10) ], interest_entries.pluck(:date)
  end

  test "months missed in a row each add their month's interest on what the last one left" do
    set_up(currency: "CAD", rate: 24, stated_as: "apr", day: 10, saved_on: Date.new(2026, 10, 1), owed: 1000)

    entries = add_due(as_of: Date.new(2026, 11, 12))

    assert_equal [ Date.new(2026, 10, 10), Date.new(2026, 11, 10) ], entries.map(&:date)
    assert_equal [ BigDecimal("20"), BigDecimal("20.4") ], entries.map(&:amount)
  end

  test "no interest for an interest day before the settings were saved" do
    set_up(currency: "CAD", rate: 24, stated_as: "apr", day: 10, saved_on: Date.new(2026, 10, 11), owed: 1000)

    assert_empty add_due(as_of: Date.new(2026, 10, 20))
    assert_equal [ Date.new(2026, 11, 10) ], add_due(as_of: Date.new(2026, 11, 10)).map(&:date)
  end

  test "interest paid each month or in the bank's records adds nothing" do
    %w[monthly bank].each do |way|
      set_up(currency: "CAD", rate: 24, stated_as: "apr", day: 10, saved_on: Date.new(2026, 10, 1), owed: 1000,
             paid: way)

      assert_empty add_due(as_of: Date.new(2026, 10, 20))
    end
    assert_equal 0, interest_entries.count
  end

  test "a card whose interest is added gets its Interest transaction too" do
    @account = accounts(:credit_card)
    @loan = @account.credit_card
    set_up(currency: "CAD", rate: 24, stated_as: "apr", day: 10, saved_on: Date.new(2026, 10, 1), owed: 500)

    assert_equal [ BigDecimal("10") ], add_due(as_of: Date.new(2026, 10, 10)).map(&:amount)
  end

  test "adding interest resyncs the account from the earliest day it added" do
    set_up(currency: "CAD", rate: 24, stated_as: "apr", day: 10, saved_on: Date.new(2026, 10, 1), owed: 1000)

    Account.any_instance.expects(:sync_later).with(window_start_date: Date.new(2026, 10, 10)).once
    add_due(as_of: Date.new(2026, 11, 12))
  end

  private
    def set_up(currency:, rate:, stated_as:, day:, saved_on:, owed:, paid: "added")
      @account.entries.destroy_all
      @account.balances.delete_all
      @account.update!(currency: currency)
      travel_to(saved_on.in_time_zone.change(hour: 9)) do
        @loan.update!(@loan.class.yearly_rate_attribute => rate, rate_stated_as: stated_as, interest_day: day,
                      interest_paid: paid, interest_added_through: nil)
      end
      @account.set_opening_anchor_balance(balance: owed, date: saved_on - 1.month)
      materialize
    end

    def materialize
      travel_to(Date.new(2026, 12, 9)) { Balance::Materializer.new(@account.reload, strategy: :forward).materialize_balances }
    end

    def add_due(as_of:)
      DebtInterest::AddedInterest.new(@loan.reload).add_due!(as_of: as_of)
    end

    def interest_entries
      @account.entries.where(source: DebtInterest::AddedInterest::SOURCE)
    end
end
