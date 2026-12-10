class AddDebtGoals < ActiveRecord::Migration[8.1]
  def up
    change_table :goals, bulk: true do |t|
      t.string :goal_type, null: false, default: "savings"
      t.references :debt_account, type: :uuid, foreign_key: { to_table: :accounts, on_delete: :cascade }, index: false
      t.integer :position
      t.date :paid_off_on
      t.datetime :payoff_celebrated_at
      t.integer :quarters_celebrated, null: false, default: 0
    end

    add_check_constraint :goals, "goal_type IN ('savings', 'debt')", name: "chk_goals_goal_type_enum"
    add_check_constraint :goals, "(goal_type = 'debt') = (debt_account_id IS NOT NULL)", name: "chk_goals_debt_account_iff_debt"
    add_check_constraint :goals, "quarters_celebrated BETWEEN 0 AND 4", name: "chk_goals_quarters_celebrated_range"
    add_index :goals, :debt_account_id, unique: true,
              where: "state IN ('active', 'paused') AND debt_account_id IS NOT NULL",
              name: "index_goals_on_debt_account_id_live"
    add_index :goals, [ :family_id, :position ]

    add_column :families, :debt_strategy, :string, null: false, default: "highest_rate"
    add_check_constraint :families, "debt_strategy IN ('highest_rate', 'my_order')", name: "chk_families_debt_strategy_enum"

    # Existing active goals take their place in the order oldest first.
    execute <<~SQL
      UPDATE goals SET position = ranked.position
      FROM (
        SELECT id, ROW_NUMBER() OVER (PARTITION BY family_id ORDER BY created_at, id) AS position
        FROM goals WHERE state = 'active'
      ) ranked
      WHERE goals.id = ranked.id
    SQL
  end

  def down
    remove_check_constraint :families, name: "chk_families_debt_strategy_enum"
    remove_column :families, :debt_strategy

    remove_index :goals, [ :family_id, :position ]
    remove_index :goals, name: "index_goals_on_debt_account_id_live"
    remove_check_constraint :goals, name: "chk_goals_quarters_celebrated_range"
    remove_check_constraint :goals, name: "chk_goals_debt_account_iff_debt"
    remove_check_constraint :goals, name: "chk_goals_goal_type_enum"
    change_table :goals, bulk: true do |t|
      t.remove_references :debt_account, foreign_key: { to_table: :accounts, on_delete: :cascade }, index: false
      t.remove :goal_type, :position, :paid_off_on, :payoff_celebrated_at, :quarters_celebrated
    end
  end
end
