class AddMonthlyStatements < ActiveRecord::Migration[8.1]
  def change
    add_column :families, :statement_day, :integer
    add_check_constraint :families, "statement_day BETWEEN 1 AND 31", name: "families_statement_day_in_month"
    add_column :accounts, :monthly_statement, :boolean, default: false, null: false
  end
end
