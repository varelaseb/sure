# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261210120000_resync_converted_balances")

# docs/specs/currency-conversion.spec.html#where-on-deploy
class ResyncConvertedBalancesMigrationTest < ActiveSupport::TestCase
  setup do
    @family = families(:empty)
    @date = 30.days.ago.to_date
  end

  test "every account converting any pair syncs from its first converted date" do
    usd = account("USD")
    usd.entries.create!(name: "CAD deposit", date: @date, amount: -100, currency: "CAD", entryable: Transaction.new)
    card = account("EUR", CreditCard.new)
    card.entries.create!(name: "GBP charge", date: @date + 1.day, amount: 10, currency: "GBP", entryable: Transaction.new)
    plain = account("USD")
    plain.entries.create!(name: "USD deposit", date: @date, amount: -100, currency: "USD", entryable: Transaction.new)

    ActiveRecord::Migration.suppress_messages { ResyncConvertedBalances.new.up }

    assert_equal [ @date ], usd.syncs.pluck(:window_start_date)
    assert_equal [ @date + 1.day ], card.syncs.pluck(:window_start_date)
    assert_equal 0, plain.syncs.count, "nothing converted"
  end

  test "a family currency change resyncs that family's converted accounts" do
    usd = account("USD")
    usd.entries.create!(name: "CAD deposit", date: @date, amount: -100, currency: "CAD", entryable: Transaction.new)
    other = families(:dylan_family).accounts.create!(name: "Other", balance: 0, currency: "USD", accountable: Depository.new)
    other.entries.create!(name: "CAD deposit", date: @date, amount: -100, currency: "CAD", entryable: Transaction.new)

    @family.update!(currency: "CAD")

    assert_equal [ @date ], usd.syncs.pluck(:window_start_date)
    assert_equal 0, other.syncs.count
  end

  private
    def account(currency, accountable = Depository.new)
      @family.accounts.create!(name: currency, balance: 0, currency: currency, accountable: accountable)
    end
end
