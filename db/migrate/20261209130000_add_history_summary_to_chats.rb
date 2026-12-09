class AddHistorySummaryToChats < ActiveRecord::Migration[8.1]
  def change
    add_column :chats, :history_summary, :text
    add_column :chats, :history_summary_through, :datetime
  end
end
