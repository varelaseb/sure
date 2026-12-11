class AddProgressToMessages < ActiveRecord::Migration[8.1]
  def change
    add_column :messages, :progress, :string
  end
end
