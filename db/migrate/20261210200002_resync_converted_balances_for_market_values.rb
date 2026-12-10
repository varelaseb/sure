# frozen_string_literal: true

# Balances and holdings materialized with a conversion were stored at the
# conservative value alone, so each account holding one syncs again to store
# its market value too (docs/specs/currency-conversion.spec.html#where-on-deploy),
# by the same resync as ResyncConvertedBalances. Only schedules syncs.
#
# A failure to schedule raises, failing db:prepare, so the release does not
# serve and the migration runs again on the next deploy.
class ResyncConvertedBalancesForMarketValues < ActiveRecord::Migration[8.1]
  # Each sync is queued after its own commit, so a queue failure raises here,
  # before the migration is recorded, not after.
  disable_ddl_transaction!

  def up
    ExchangeRate::BalanceRefresh.resync_converted
  end

  def down
    # A resync does not need to be undone.
  end
end
