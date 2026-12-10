class ReplaceMonthlyStatementWithStatementCadence < ActiveRecord::Migration[8.1]
  def up
    add_column :accounts, :statement_cadence, :string
    add_check_constraint :accounts, "statement_cadence IN ('monthly', 'quarterly')", name: "accounts_statement_cadence_known"
    execute "UPDATE accounts SET statement_cadence = 'monthly' WHERE monthly_statement"
    remove_column :accounts, :monthly_statement
  end

  def down
    add_column :accounts, :monthly_statement, :boolean, default: false, null: false
    execute "UPDATE accounts SET monthly_statement = TRUE WHERE statement_cadence IS NOT NULL"
    remove_check_constraint :accounts, name: "accounts_statement_cadence_known"
    remove_column :accounts, :statement_cadence
  end
end
