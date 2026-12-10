# Each figure Sure materializes with a conversion keeps its market value
# beside it, NULL where it equals the conservative one
# (docs/specs/currency-conversion.spec.html#where-everywhere, MarketValued).
class AddMarketValuesToMaterializedFigures < ActiveRecord::Migration[8.1]
  def change
    change_table :balances, bulk: true do |t|
      t.decimal :market_start_balance, precision: 19, scale: 4
      t.decimal :market_end_balance, precision: 19, scale: 4
      t.decimal :market_end_cash_balance, precision: 19, scale: 4
      t.decimal :market_net_market_flows, precision: 19, scale: 4
    end

    change_table :holdings, bulk: true do |t|
      t.decimal :market_price, precision: 19, scale: 4
      t.decimal :market_amount, precision: 19, scale: 4
    end

    change_table :accounts, bulk: true do |t|
      t.decimal :market_balance, precision: 19, scale: 4
      t.decimal :market_cash_balance, precision: 19, scale: 4
    end
  end
end
