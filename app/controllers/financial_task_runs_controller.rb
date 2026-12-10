# Do it: hands a task kind to Aside, for one bill occurrence it pays or for the
# kind alone (docs/specs/financial-tasks.spec.html#run-press).
class FinancialTaskRunsController < ApplicationController
  before_action :require_admin!

  def create
    kind = Current.family.financial_task_kinds.find(params[:financial_task_kind_id])
    occurrence = Current.family.recurring_occurrences.find(params[:occurrence_id]) if params[:occurrence_id].present?

    kind.start_run!(occurrence: occurrence)
    redirect_to financial_tasks_path
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
    redirect_to financial_tasks_path, alert: t(".already_with_aside")
  rescue FinancialTaskKind::BillNotPaid
    redirect_to financial_tasks_path, alert: t(".not_paid_by_kind")
  end
end
