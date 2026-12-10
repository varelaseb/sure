# The Financial tasks page: Coming due, Tasks and Runs
# (docs/specs/financial-tasks.spec.html#what). The family's owner hands tasks
# to Aside from here, so it is his alone.
class FinancialTasksController < ApplicationController
  before_action :require_admin!

  def index
    @kinds = Current.family.financial_task_kinds.alphabetically
                    .includes(:runs, bills: :merchant).to_a
    @kinds_by_id = @kinds.index_by(&:id)
    @coming_due = FinancialTaskKind.coming_due(Current.family, user: Current.user)
    @runs = Current.family.financial_task_runs.newest_first
                   .includes(:kind, :recurring_transaction).to_a
  end
end
