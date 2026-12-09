# frozen_string_literal: true

# Balances materialized with a CAD/COP conversion were converted at market;
# Sure now converts the pair at its own rate
# (docs/specs/currency-conversion.spec.html#where-on-deploy), so each account
# holding one syncs again. Only schedules syncs.
#
# A failure to schedule raises, failing db:prepare, so the release does not
# serve and the migration runs again on the next boot; a sync already
# scheduled merges into the one it schedules then.
class ResyncCadCopConvertedBalances < ActiveRecord::Migration[8.1]
  # Each sync is queued after its own commit, so a queue failure raises here,
  # before the migration is recorded, not after.
  disable_ddl_transaction!

  def up
    ExchangeRate::BalanceRefresh.resync_converted(from: "CAD", to: "COP")
    ExchangeRate::BalanceRefresh.resync_converted(from: "COP", to: "CAD")
  end

  def down
    # A resync does not need to be undone.
  end
end
