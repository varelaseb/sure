# One monthly budget proposal per family and month (docs/specs/budget-rebuild.spec.html),
# and its push in the one delivery ledger.
class CreateBudgetProposals < ActiveRecord::Migration[8.1]
  def change
    create_table :budget_proposals, id: :uuid do |t|
      t.references :family, null: false, type: :uuid, foreign_key: { on_delete: :cascade }, index: false
      t.references :user, null: false, type: :uuid, foreign_key: { on_delete: :cascade }
      t.references :chat, type: :uuid, foreign_key: { on_delete: :nullify }
      t.date :start_date, null: false
      t.datetime :drafted_at
      t.timestamps
    end
    add_index :budget_proposals, [ :family_id, :start_date ], unique: true

    add_reference :push_deliveries, :budget_proposal, type: :uuid, foreign_key: { on_delete: :cascade }
    add_index :push_deliveries, [ :subscription_type, :subscription_id, :budget_proposal_id ], unique: true,
      where: "budget_proposal_id IS NOT NULL", name: "index_push_deliveries_on_channel_budget_proposal"
  end
end
