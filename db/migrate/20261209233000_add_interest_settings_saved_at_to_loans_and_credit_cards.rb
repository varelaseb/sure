# When a debt's interest settings were last saved; no interest is due or added
# for an interest day before it. Debts already set up count from their last
# update.
class AddInterestSettingsSavedAtToLoansAndCreditCards < ActiveRecord::Migration[8.1]
  TABLES = %i[loans credit_cards].freeze

  def change
    TABLES.each do |table|
      add_column table, :interest_settings_saved_at, :datetime

      reversible do |dir|
        dir.up do
          execute "UPDATE #{table} SET interest_settings_saved_at = updated_at WHERE interest_paid IS NOT NULL"
        end
      end
    end
  end
end
