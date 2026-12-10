# Drafts the month's proposal (docs/specs/budget-rebuild.spec.html#when): the assistant judges
# the bursts and the Strategy's cut order, Sure fits the numbers, opens the proposal's chat and
# sends its notification. When the assistant cannot draft, the proposal is dropped and the next
# day's run tries again, until the month starts; nothing is sent for a proposal not written.
class BudgetProposal::Drafting
  include Ai::Requester
  ai_feature :budget_proposal

  def self.from_ai_job(window:, family_id:, id:, **)
    window.take_matching { |ids| ids }
    new(BudgetProposal.find_by!(id: id, family_id: family_id))
  end

  attr_reader :proposal

  def initialize(proposal)
    @proposal = proposal
  end

  def ai_generation
    return if proposal.drafted? || proposal.started?

    # The owner may have turned AI off since the run was queued.
    availability = Ai.availability(self.class.ai_feature, family: family, user: user)
    raise Ai::Error::Unavailable.new(availability.reason) unless availability.available?

    memory = Assistant::Memory.new(user)
    Ai::Generations::DraftBudgetProposal.new(
      month: proposal.start_date.strftime(BudgetProposal::Draft::MONTH_FORMAT),
      categories: draft.spending_history, pace: draft.pace_records, notifications: draft.notifications_sent,
      strategy: memory.strategy, other: memory.other,
      family: family, user: user
    )
  end

  def apply_ai(result)
    return 0 if proposal.started?

    choices = result.value
    proposal.open_chat!(draft(set_aside: choices[:set_aside], count: choices[:count], cut_order: Array(choices[:cut_order]).pluck(:category)))
    1
  end

  def ai_finished(_count) = proposal.deliver!

  def ai_failed(error)
    DebugLogEntry.capture(
      category: "budget_proposal", level: "warn", message: "The assistant could not draft the budget proposal",
      source: self.class.name, family: family, user: user,
      metadata: { error_class: error.class.name, error_message: error.message.to_s.truncate(500), budget_proposal_id: proposal.id }
    )
    proposal.destroy! unless proposal.reload.drafted?
  end

  def ai_correlation_id = "budget_proposal:#{proposal.id}"

  private
    def family = proposal.family

    def user = proposal.user

    def draft(**choices)
      @drafts ||= {}
      @drafts[choices] ||= BudgetProposal::Draft.new(family: family, user: user, start_date: proposal.start_date, **choices)
    end
end
