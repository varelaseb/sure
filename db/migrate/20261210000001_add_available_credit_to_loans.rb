class AddAvailableCreditToLoans < ActiveRecord::Migration[8.1]
  def change
    add_column :loans, :available_credit, :decimal, precision: 10, scale: 2
  end
end
