# The month's budget proposal (docs/specs/budget-rebuild.spec.html): one per family and month,
# drafted for the family's owner five days before the month starts, landed in a chat of its
# own and announced by its own push (#when, #approve). A row is written when drafting starts;
# a draft that fails is dropped so the next day's run tries again.
class BudgetProposal < ApplicationRecord
  DAYS_BEFORE = 5

  belongs_to :family
  belongs_to :user
  belongs_to :chat, optional: true
  has_many :push_deliveries, dependent: :destroy

  class << self
    # The start of the budget period a proposal is due for on `today`: the next one, from
    # DAYS_BEFORE days before it starts until it starts; nil outside that window.
    def due_start_date(family, today)
      _start, period_end = Budget.period_for(today, family: family)
      next_start = period_end + 1
      next_start if today >= next_start - DAYS_BEFORE
    end

    # Who receives the proposal, the family's owner: its first active admin with AI turned on.
    def recipient_for(family)
      family.users.where(active: true).order(:created_at).find { |user| user.admin? && user.ai_enabled? }
    end

    # Starts drafting the family's proposal when one is due and none was drafted for that month.
    def draft_due!(family, today: family.local_date)
      start_date = due_start_date(family, today)
      return unless start_date
      return if exists?(family: family, start_date: start_date)

      user = recipient_for(family)
      return unless user && Ai.available?(:budget_proposal, family: family, user: user)
      return unless BudgetProposal::Draft.new(family: family, user: user, start_date: start_date).eligible?

      transaction do
        proposal = create!(family: family, user: user, start_date: start_date)
        Ai::GenerationRun.enqueue(:budget_proposal, family: family, ids: [ proposal.id ], id: proposal.id)
        proposal
      end
    rescue ActiveRecord::RecordNotUnique
      nil
    end
  end

  def drafted?
    drafted_at.present?
  end

  def started?
    family.local_date >= start_date
  end

  # The get_budget_proposal call the chat's first message carries: the proposal's exact numbers.
  def opening_call
    ToolCall::Function.joins(:message).find_by(messages: { chat_id: chat_id }, provider_id: opening_call_id) if chat_id
  end

  # Opens the owner's chat for the month with the proposal as the assistant's first message.
  # The message carries the proposal as the get_budget_proposal call it is, which the chat's
  # instructions give the assistant when the owner answers (Assistant::Configurable).
  def open_chat!(draft)
    with_lock do
      next if drafted?

      message = AssistantMessage.new(content: draft.markdown, ai_model: Chat.default_model, status: :complete)
      message.tool_calls << ToolCall::Function.new(
        provider_id: opening_call_id, provider_call_id: "budget_proposal_#{id.delete("-")}",
        function_name: Assistant::Function::GetBudgetProposal.name,
        function_arguments: draft.arguments, function_result: draft.to_h
      )
      chat = user.chats.create!(title: I18n.t("budget_proposals.chat_title", month: draft.month_name), messages: [ message ])
      update!(chat: chat, drafted_at: Time.current)
    end
  end

  # The Budget proposal notification, to each of the owner's phones that allowed
  # notifications (#approve). Sent on its own, never with the daily notification.
  def deliver!
    return unless drafted? && WebPushSubscription.channel_ready?

    user.web_push_subscriptions.includes(:session, :user).select(&:eligible?).each do |subscription|
      PushDelivery.for_budget_proposal(subscription, self)
    end
    PushDelivery.enqueue_budget_proposal_deliveries(self)
  end

  # Lock-screen text names the month and never an amount; pressing it opens the chat.
  def payload
    {
      title: I18n.t("budget_proposals.notification.title"),
      body: I18n.t("budget_proposals.notification.body", month: I18n.l(start_date, format: "%B")),
      tag: "budget-proposal-#{start_date.iso8601}",
      data: { path: Rails.application.routes.url_helpers.chat_path(chat_id) }
    }
  end

  private
    def opening_call_id = "budget_proposal_#{id}"
end
