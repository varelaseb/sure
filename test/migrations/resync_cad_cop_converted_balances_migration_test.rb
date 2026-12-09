# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261209120000_resync_cad_cop_converted_balances")

# docs/specs/currency-conversion.spec.html#where-on-deploy
class ResyncCadCopConvertedBalancesMigrationTest < ActiveSupport::TestCase
  setup do
    @family = families(:empty)
    @date = 30.days.ago.to_date
  end

  test "accounts converting CAD into COP or COP into CAD sync from their first converted date" do
    cop = account("COP")
    cop.entries.create!(name: "CAD deposit", date: @date, amount: -100, currency: "CAD", entryable: Transaction.new)
    cad = account("CAD")
    cad.entries.create!(name: "COP deposit", date: @date + 1.day, amount: -1000, currency: "COP", entryable: Transaction.new)
    usd = account("USD")
    usd.entries.create!(name: "CAD deposit", date: @date, amount: -100, currency: "CAD", entryable: Transaction.new)

    run_migration

    assert_equal [ @date ], cop.syncs.pluck(:window_start_date)
    assert_equal [ @date + 1.day ], cad.syncs.pluck(:window_start_date)
    assert_equal 0, usd.syncs.count, "CAD into USD converts at market, as before"
  end

  test "a failure on one direction still resyncs the other" do
    cad = account("CAD")
    cad.entries.create!(name: "COP deposit", date: @date, amount: -1000, currency: "COP", entryable: Transaction.new)
    ExchangeRate::BalanceRefresh.expects(:resync_converted).with(from: "CAD", to: "COP").raises(RuntimeError, "queue down")
    ExchangeRate::BalanceRefresh.expects(:resync_converted).with(from: "COP", to: "CAD").once

    migration = ResyncCadCopConvertedBalances.new
    migration.expects(:say).with(regexp_matches(/CAD to COP.*queue down/))
    migration.up
  end

  private
    def account(currency)
      @family.accounts.create!(name: currency, balance: 0, currency: currency, accountable: Depository.new)
    end

    def run_migration
      ActiveRecord::Migration.suppress_messages { ResyncCadCopConvertedBalances.new.up }
    end
end
