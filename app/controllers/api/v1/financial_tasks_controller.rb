# frozen_string_literal: true

# The financial tasks seam of Sure's API (docs/specs/financial-tasks.spec.html#boundary-tasks):
# the box's task relay takes each started run and writes back its report, and
# the box's daily check reads the bills coming due to pay by hand. The page
# is the family owner's alone, and so is this.
class Api::V1::FinancialTasksController < Api::V1::BaseController
  OUTCOMES = %w[done stopped unreachable].freeze

  before_action :ensure_read_scope, only: [ :coming_due, :runs_to_relay ]
  before_action :ensure_write_scope, only: [ :take_run, :report_run ]
  before_action :ensure_admin
  before_action :set_run, only: [ :take_run, :report_run ]

  def coming_due
    @occurrences = FinancialTaskKind.coming_due(family, user: current_resource_owner)
    @started_occurrence_ids = family.financial_task_runs.where(recurring_occurrence_id: @occurrences.map(&:id))
                                    .distinct.pluck(:recurring_occurrence_id).to_set

    render :coming_due
  end

  def runs_to_relay
    @runs = family.financial_task_runs.to_relay.order(:started_at)
                  .includes(:kind, recurring_occurrence: :recurring_transaction, recurring_transaction: [ :merchant, :account ]).to_a

    render :runs_to_relay
  end

  def take_run
    unless @run.take!
      render_conflict("This run was already taken or is no longer with Aside")
      return
    end

    render :run
  end

  def report_run
    outcome = params[:outcome].to_s
    unless outcome.in?(OUTCOMES)
      render_validation_error("outcome must be one of #{OUTCOMES.join(", ")}")
      return
    end

    unless @run.with_aside?
      render_conflict("This run already ended")
      return
    end

    if outcome == "unreachable"
      @run.unreachable!
    else
      @run.record_report!(outcome: outcome, attributes: report_params.to_h)
    end

    render :run
  end

  private

    def family
      current_resource_owner.family
    end

    def set_run
      raise ActiveRecord::RecordNotFound unless valid_uuid?(params[:id])

      @run = family.financial_task_runs.find(params[:id])
    end

    def report_params
      params.fetch(:report, {}).permit(
        :summary, :script_change, :aside_url, :stopped_at, :need,
        steps: [ :kind, :text, :minutes, :amount, :currency, :payee, :account, :approved_at, :decision ]
      )
    end

    def render_conflict(message)
      render json: { error: "conflict", message: message }, status: :conflict
    end

    def ensure_write_scope
      authorize_scope!(:write)
    end

    def ensure_admin
      return if current_resource_owner.admin?

      render json: {
        error: "forbidden",
        message: "Financial tasks require a family admin"
      }, status: :forbidden
    end
end
