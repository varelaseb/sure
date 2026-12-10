require "test_helper"

class AddDebtInterestJobTest < ActiveJob::TestCase
  setup do
    @loan_account = accounts(:loan)
    @card_account = accounts(:credit_card)
    [ @loan_account, @card_account ].each { |account| account.update!(currency: "CAD") }

    travel_to Time.zone.local(2026, 10, 1, 9) do
      @loan_account.loan.update!(interest_rate: 24, interest_day: 10, interest_paid: "added")
      @card_account.credit_card.update!(apr: 24, interest_day: 10, interest_paid: "monthly")
    end

    [ @loan_account, @card_account ].each do |account|
      account.entries.destroy_all
      account.set_opening_anchor_balance(balance: 1000, date: Date.new(2026, 9, 1))
      travel_to(Date.new(2026, 10, 20)) { Balance::Materializer.new(account.reload, strategy: :forward).materialize_balances }
    end
  end

  test "adds interest to each active debt whose interest is added, once however often it runs" do
    travel_to Time.zone.local(2026, 10, 15, 12) do
      2.times { AddDebtInterestJob.perform_now }
    end

    assert_equal [ [ Date.new(2026, 10, 10), BigDecimal("20") ] ], interest_on(@loan_account).pluck(:date, :amount)
    assert_empty interest_on(@card_account)
  end

  test "a debt whose account is not active gets none" do
    @loan_account.disable!

    travel_to(Time.zone.local(2026, 10, 15, 12)) { AddDebtInterestJob.perform_now }

    assert_empty interest_on(@loan_account)
  end

  test "one debt failing does not stop the others" do
    @card_account.credit_card.update!(interest_paid: "added")
    DebtInterest::AddedInterest.expects(:add_due!).twice.raises(StandardError, "boom").then.returns([])

    assert_nothing_raised do
      travel_to(Time.zone.local(2026, 10, 15, 12)) { AddDebtInterestJob.perform_now }
    end
  end

  private
    def interest_on(account)
      account.entries.where(source: DebtInterest::AddedInterest::SOURCE)
    end
end
