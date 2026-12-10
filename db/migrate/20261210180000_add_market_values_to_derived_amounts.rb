# Amounts Sure stores after working them out from converted spending keep
# their market value beside them, NULL where it equals the conservative one
# (docs/specs/currency-conversion.spec.html#where-everywhere, MarketValued):
# a budget line's rollover, which Budget::RolloverCalculator fills on each
# chain's next recompute, and a months-of-expenses reserve's target, which
# RefreshMaintainedGoalTargetsJob fills on its next run.
class AddMarketValuesToDerivedAmounts < ActiveRecord::Migration[8.1]
  def change
    add_column :budget_categories, :market_rolled_over_amount, :decimal, precision: 19, scale: 4
    add_column :goals, :market_target_amount, :decimal, precision: 19, scale: 4
  end
end
