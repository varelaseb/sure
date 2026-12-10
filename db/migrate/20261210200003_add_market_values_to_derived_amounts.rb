# Amounts Sure stores after working them out from converted spending keep
# their market value beside them, NULL where it equals the conservative one
# (docs/specs/currency-conversion.spec.html#where-everywhere, MarketValued):
# a budget line's rollover, which Budget::RolloverCalculator fills on each
# chain's next recompute, and a months-of-expenses reserve's target, which
# the RefreshMaintainedGoalTargetsJob this schedules fills now, not at its
# next monthly run (#where-on-deploy).
#
# A failure to schedule raises, failing db:prepare, so the release does not
# serve and the migration runs again on the next deploy.
class AddMarketValuesToDerivedAmounts < ActiveRecord::Migration[8.1]
  # The job is queued once the columns exist, outside any transaction, so a
  # queue failure raises here, before the migration is recorded; the columns
  # are added only if missing, so that rerun goes through.
  disable_ddl_transaction!

  def up
    add_column :budget_categories, :market_rolled_over_amount, :decimal, precision: 19, scale: 4, if_not_exists: true
    add_column :goals, :market_target_amount, :decimal, precision: 19, scale: 4, if_not_exists: true
    Goal.reset_column_information
    RefreshMaintainedGoalTargetsJob.perform_later
  end

  def down
    remove_column :goals, :market_target_amount, if_exists: true
    remove_column :budget_categories, :market_rolled_over_amount, if_exists: true
  end
end
