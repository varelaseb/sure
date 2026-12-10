# Runs once a day; each family whose next budget period starts within
# BudgetProposal::DAYS_BEFORE days gets its proposal drafted, and a draft that
# failed the day before is tried again (BudgetProposal.draft_due!).
class DraftBudgetProposalsJob < ApplicationJob
  queue_as :scheduled

  def perform
    Family.find_each do |family|
      BudgetProposal.draft_due!(family)
    rescue StandardError => e
      # One family's bad data must not hold back everyone else's proposal.
      Rails.error.report(e, handled: true, context: { family_id: family.id })
    end
  end
end
