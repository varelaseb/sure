# Each change of a budget's or a budget line's pace verdict, for the
# assistant (docs/specs/spending-pace.spec.html#pace-record).
class CreatePaceVerdicts < ActiveRecord::Migration[8.1]
  def change
    create_table :pace_verdicts, id: :uuid do |t|
      t.references :family, null: false, type: :uuid, foreign_key: { on_delete: :cascade }
      t.references :budget, null: false, type: :uuid, foreign_key: { on_delete: :cascade }, index: false
      t.references :category, type: :uuid, foreign_key: { on_delete: :cascade }, index: false
      t.date :week_start_date, null: false
      t.string :verdict, null: false
      t.decimal :behind, precision: 19, scale: 4, null: false, default: 0
      t.integer :weeks_behind, null: false, default: 0
      t.string :currency, null: false
      t.timestamps
    end
    add_index :pace_verdicts, [ :budget_id, :category_id, :created_at ]
    add_check_constraint :pace_verdicts, "verdict IN ('on_pace', 'ease_off', 'slow_down', 'over_budget')",
      name: "chk_pace_verdicts_verdict"
  end
end
