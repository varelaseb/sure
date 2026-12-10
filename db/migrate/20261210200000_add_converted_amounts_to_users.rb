class AddConvertedAmountsToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :converted_amounts, :string, null: false, default: "conservative"
  end
end
