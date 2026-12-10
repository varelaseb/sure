# When the box's task relay took the run to send Aside its job, so each run
# is sent once (docs/specs/financial-tasks.spec.html#run-relay).
class AddTakenAtToFinancialTaskRuns < ActiveRecord::Migration[8.1]
  def change
    add_column :financial_task_runs, :taken_at, :datetime
  end
end
