# Task kinds the owner has Aside do, the bills each pays, and each run
# started from Sure (docs/specs/financial-tasks.spec.html#what).
class CreateFinancialTasks < ActiveRecord::Migration[8.1]
  def change
    create_table :financial_task_kinds, id: :uuid do |t|
      t.references :family, null: false, type: :uuid, foreign_key: { on_delete: :cascade }, index: false
      t.string :name, null: false
      t.timestamps
    end
    add_index :financial_task_kinds, [ :family_id, :name ], unique: true

    # A bill is paid by at most one task kind.
    create_table :financial_task_kind_bills, id: :uuid do |t|
      t.references :financial_task_kind, null: false, type: :uuid, foreign_key: { on_delete: :cascade }
      t.references :recurring_transaction, null: false, type: :uuid, foreign_key: { on_delete: :cascade }, index: { unique: true }
      t.timestamps
    end

    # Runs are a kept log: a kind or bill removed later leaves its runs, which
    # keep the kind's name as it ran.
    create_table :financial_task_runs, id: :uuid do |t|
      t.references :family, null: false, type: :uuid, foreign_key: { on_delete: :cascade }, index: false
      t.references :financial_task_kind, type: :uuid, foreign_key: { on_delete: :nullify }, index: false
      t.string :kind_name, null: false
      t.references :recurring_transaction, type: :uuid, foreign_key: { on_delete: :nullify }
      t.references :recurring_occurrence, type: :uuid, foreign_key: { on_delete: :nullify }
      t.string :state, null: false, default: "with_aside"
      t.datetime :started_at, null: false
      t.datetime :finished_at
      # When the box's task relay took the run to send Aside its job, so each
      # run is sent once.
      t.datetime :taken_at
      t.jsonb :report, null: false, default: {}
      t.timestamps
    end
    add_index :financial_task_runs, [ :family_id, :started_at ]
    add_index :financial_task_runs, [ :financial_task_kind_id, :started_at ]
    add_index :financial_task_runs, :financial_task_kind_id, unique: true, where: "state = 'with_aside'",
      name: "index_financial_task_runs_one_with_aside_per_kind"
    add_check_constraint :financial_task_runs, "state IN ('with_aside', 'done', 'stopped')",
      name: "chk_financial_task_runs_state"
  end
end
