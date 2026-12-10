# One run of a task kind started from Sure by Do it: with Aside from the
# press until Aside reports it done or stopped, or the box's task relay gives
# up on reaching Aside (docs/specs/financial-tasks.spec.html#states-table).
# While with Aside the run holds no steps; they arrive with the report.
class FinancialTaskRun < ApplicationRecord
  belongs_to :family
  belongs_to :kind, class_name: "FinancialTaskKind", foreign_key: :financial_task_kind_id, optional: true, inverse_of: :runs
  # The bill this run paid, kept apart from its occurrence so the run still
  # names the bill if the occurrence is later regenerated away.
  belongs_to :recurring_transaction, optional: true
  belongs_to :recurring_occurrence, optional: true

  enum :state, { with_aside: "with_aside", done: "done", stopped: "stopped" }, validate: true

  validates :kind_name, :started_at, presence: true
  validate :one_with_aside_per_kind, if: :with_aside?

  scope :newest_first, -> { order(started_at: :desc, created_at: :desc) }
  # Runs with Aside the box's task relay has not yet taken to send Aside.
  scope :to_relay, -> { with_aside.where(taken_at: nil) }

  # Marks the run taken by the relay, so Aside gets one job for it. False when
  # another take got there first or the run is no longer with Aside.
  def take!
    taken = self.class.to_relay.where(id: id).update_all(taken_at: Time.current, updated_at: Time.current) == 1
    reload
    taken
  end

  # Whether the kind has no done run before this one, so no script yet for
  # Aside to follow (docs/specs/financial-tasks.spec.html#job-table).
  def first_run?
    kind.nil? || !kind.runs.done.where.not(id: id).exists?
  end

  def report
    @report ||= Report.new(self[:report])
  end

  # Aside's report, as the box's task relay brings it back: `outcome` is
  # "done" or "stopped", `attributes` what FinancialTaskRun::Report reads.
  def record_report!(outcome:, attributes:)
    finish!(outcome, Report.new(attributes).to_h)
  end

  # The relay gave up on reaching Aside, such as while the Mac slept.
  def unreachable!
    finish!("stopped", Report.new("unreachable" => true).to_h)
  end

  private
    def finish!(outcome, report_hash)
      raise ArgumentError, "a run ends done or stopped, not #{outcome.inspect}" unless outcome.to_s.in?(%w[done stopped])
      raise ActiveRecord::RecordInvalid.new(self), "the run already ended" unless with_aside?

      @report = nil
      update!(state: outcome.to_s, report: report_hash, finished_at: Time.current)
    end

    def one_with_aside_per_kind
      return if kind.nil?

      others = FinancialTaskRun.with_aside.where(financial_task_kind_id: financial_task_kind_id).where.not(id: id)
      errors.add(:base, :already_with_aside) if others.exists?
    end
end
