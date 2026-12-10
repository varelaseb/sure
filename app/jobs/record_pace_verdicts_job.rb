# Keeps each current budget's pace verdict records up to date
# (docs/specs/spending-pace.spec.html#pace-record), whether or not anyone
# opens Home: a verdict changes as spending lands and as the weeks turn.
class RecordPaceVerdictsJob < ApplicationJob
  queue_as :scheduled

  def perform
    today = Date.current
    Budget.where("start_date <= :today AND end_date >= :today", today: today)
          .where("budgeted_spending > 0").includes(:family).find_each do |budget|
      budget.record_pace_verdicts!
    rescue StandardError => e
      # One family's bad data must not hold back everyone else's records.
      Rails.error.report(e, handled: true, context: { budget_id: budget.id })
    end
  end
end
