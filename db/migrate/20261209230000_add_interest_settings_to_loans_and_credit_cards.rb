# A debt's yearly rate stays in its existing column (a loan's interest_rate, a
# card's apr); these say how that rate is stated, the day of the month its
# interest falls due, and how that interest is paid; when those settings were
# last saved, since no interest falls on a day before it; and the last
# interest day whose interest was added to the balance.
class AddInterestSettingsToLoansAndCreditCards < ActiveRecord::Migration[8.1]
  TABLES = %i[loans credit_cards].freeze

  def change
    TABLES.each do |table|
      add_column table, :rate_stated_as, :string, null: false, default: "apr"
      add_column table, :interest_day, :integer
      add_column table, :interest_paid, :string
      add_column table, :interest_settings_saved_at, :datetime
      add_column table, :interest_added_through, :date

      add_check_constraint table, "rate_stated_as IN ('apr', 'ea')", name: "chk_#{table}_rate_stated_as"
      add_check_constraint table, "interest_day >= 1 AND interest_day <= 31", name: "chk_#{table}_interest_day"
      add_check_constraint table, "interest_paid IS NULL OR interest_paid IN ('monthly', 'added', 'bank')",
                           name: "chk_#{table}_interest_paid"
    end
  end
end
