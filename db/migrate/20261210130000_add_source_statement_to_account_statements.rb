class AddSourceStatementToAccountStatements < ActiveRecord::Migration[8.1]
  def change
    add_reference :account_statements, :source_statement, type: :uuid, index: { where: "source_statement_id IS NOT NULL" },
                  foreign_key: { to_table: :account_statements, on_delete: :cascade }
  end
end
