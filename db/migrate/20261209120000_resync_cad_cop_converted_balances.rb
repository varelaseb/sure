# frozen_string_literal: true

# Balances materialized with a CAD/COP conversion were converted at market;
# Sure now converts the pair at its own rate
# (docs/specs/currency-conversion.spec.html#where-on-deploy), so each account
# holding one syncs again. Only schedules syncs.
class ResyncCadCopConvertedBalances < ActiveRecord::Migration[8.1]
  # Each sync is queued after its own commit, so a queue failure is rescued
  # here rather than aborting the migration.
  disable_ddl_transaction!

  def up
    [ %w[CAD COP], %w[COP CAD] ].each do |from, to|
      ExchangeRate::BalanceRefresh.resync_converted(from: from, to: to)
    rescue => e
      say "Could not schedule the #{from} to #{to} balance resync (#{e.message}); those accounts convert at Sure's rate on their next full sync"
    end
  end

  def down
    # A resync does not need to be undone.
  end
end
