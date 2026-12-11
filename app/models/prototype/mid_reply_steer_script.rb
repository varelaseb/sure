module Prototype
  # Scripted playback of the SUR-127 mid-reply steering flow for /prototype/mid-reply-steer
  # (development and test only). Uses the same UserMessage/AssistantMessage records and chat
  # partials the live assistant uses; only the household seed and scripted responses are synthetic.
  class MidReplySteerScript
    PROTOTYPE_EMAIL = "prototype-mid-reply-steer@example.com".freeze
    CHAT_TITLE = "Categorize uncategorized transactions".freeze
    INITIAL_USER_PROMPT = "Categorize my 411 uncategorized transactions".freeze
    INITIAL_ASSISTANT_WORDS = "Found 411 uncategorized transactions. Starting with the largest merchants first.".freeze
    INITIAL_PROGRESS = "Creating a rule for Rappi".freeze
    STEERED_PROGRESS = "Looking at March uncategorized transactions".freeze
    STEERED_REPLY_WORDS = "Skipped transfers and categorized 28 March transactions across 6 merchants.".freeze
    AI_MODEL = "prototype-mid-reply-steer".freeze

    TAKE_DELAY_MS = 1800
    DONE_DELAY_MS = 2000

    TakeResult = Data.define(:initial_assistant_message, :taken_user_messages, :steered_assistant_message)

    class << self
      def seed_user!
        user = User.find_by(email: PROTOTYPE_EMAIL)
        return ensure_user_ready!(user) if user

        family = Family.create!(
          name: "Alex's Family",
          currency: "USD",
          country: "US",
          locale: "en"
        )

        user = family.users.create!(
          first_name: "Alex",
          last_name: "Rivera",
          email: PROTOTYPE_EMAIL,
          password: SecureRandom.hex(24),
          role: "admin",
          ai_enabled: true,
          show_sidebar: true,
          show_ai_sidebar: true,
          ui_layout: "dashboard",
          onboarded_at: 1.week.ago
        )

        seed_household!(family, user)
        user
      end

      def start_run!(user)
        user.chats.where(title: CHAT_TITLE).where("created_at < ?", 10.minutes.ago).destroy_all

        chat = user.chats.create!(title: CHAT_TITLE)
        # Insert directly so UserMessage#request_response_later does not enqueue a real LLM job.
        UserMessage.insert!({
          id: SecureRandom.uuid,
          chat_id: chat.id,
          type: "UserMessage",
          content: INITIAL_USER_PROMPT,
          ai_model: AI_MODEL,
          status: "complete",
          created_at: 4.seconds.ago,
          updated_at: 4.seconds.ago
        })

        assistant_id = SecureRandom.uuid
        AssistantMessage.insert!({
          id: assistant_id,
          chat_id: chat.id,
          type: "AssistantMessage",
          content: INITIAL_ASSISTANT_WORDS,
          ai_model: AI_MODEL,
          status: "pending",
          progress: INITIAL_PROGRESS,
          created_at: 2.seconds.ago,
          updated_at: 2.seconds.ago
        })

        user.update_columns(last_viewed_chat_id: chat.id)
        [ chat, AssistantMessage.find(assistant_id) ]
      end

      def queue_steer!(chat:, content:)
        cleaned = content.to_s.strip
        return [ nil, queued_messages_for(chat) ] if cleaned.blank?

        now = Time.current
        message_id = SecureRandom.uuid
        UserMessage.insert!({
          id: message_id,
          chat_id: chat.id,
          type: "UserMessage",
          content: cleaned,
          ai_model: AI_MODEL,
          status: "pending",
          created_at: now,
          updated_at: now
        })

        [ UserMessage.find(message_id), queued_messages_for(chat) ]
      end

      def take_steer!(chat:)
        assistants = chat.messages.where(type: "AssistantMessage").ordered.to_a
        initial_assistant = assistants.first
        existing_steered = assistants.second

        if existing_steered
          return TakeResult.new(
            initial_assistant_message: initial_assistant,
            taken_user_messages: [],
            steered_assistant_message: existing_steered
          )
        end

        now = Time.current

        if initial_assistant&.pending?
          AssistantMessage.where(id: initial_assistant.id)
                          .update_all(status: "complete", progress: nil, updated_at: now)
          initial_assistant.reload
        end

        pending_users = queued_messages_for(chat)
        pending_users.each_with_index do |user_message, index|
          ts = now + (index * 0.001)
          UserMessage.where(id: user_message.id)
                     .update_all(status: "complete", created_at: ts, updated_at: ts)
          user_message.reload
        end

        steered_id = SecureRandom.uuid
        steered_ts = now + 0.5
        AssistantMessage.insert!({
          id: steered_id,
          chat_id: chat.id,
          type: "AssistantMessage",
          content: "",
          ai_model: AI_MODEL,
          status: "pending",
          progress: STEERED_PROGRESS,
          created_at: steered_ts,
          updated_at: steered_ts
        })

        TakeResult.new(
          initial_assistant_message: initial_assistant,
          taken_user_messages: pending_users,
          steered_assistant_message: AssistantMessage.find(steered_id)
        )
      end

      def finish_steer!(chat:)
        steered_assistant = chat.messages.where(type: "AssistantMessage").ordered.last
        return nil unless steered_assistant

        if steered_assistant.pending?
          AssistantMessage.where(id: steered_assistant.id)
                          .update_all(
                            content: STEERED_REPLY_WORDS,
                            status: "complete",
                            progress: nil,
                            updated_at: Time.current
                          )
          steered_assistant.reload
        end

        steered_assistant
      end

      def queued_messages_for(chat)
        chat.messages.where(type: "UserMessage", status: "pending").ordered.to_a
      end

      private
        def ensure_user_ready!(user)
          attrs = {}
          attrs[:ai_enabled] = true unless user.ai_enabled
          attrs[:show_sidebar] = true unless user.show_sidebar
          attrs[:show_ai_sidebar] = true unless user.show_ai_sidebar
          attrs[:onboarded_at] = 1.week.ago if user.onboarded_at.nil?
          user.update_columns(attrs) if attrs.any?
          seed_household!(user.family, user) if user.family.accounts.none?
          ensure_current_budget!(user.family)
          user
        end

        def seed_household!(family, user)
          family.accounts.create!(
            owner: user,
            name: "Everyday Checking",
            balance: 4820,
            currency: "USD",
            accountable: Depository.new(subtype: "checking"),
            status: "active"
          )
          family.accounts.create!(
            owner: user,
            name: "High-Yield Savings",
            balance: 18500,
            currency: "USD",
            accountable: Depository.new(subtype: "savings"),
            status: "active"
          )
          family.accounts.create!(
            owner: user,
            name: "Sapphire Card",
            balance: 1240,
            currency: "USD",
            accountable: CreditCard.new,
            status: "active"
          )
          ensure_current_budget!(family)
        end

        def ensure_current_budget!(family)
          month_start = Date.current.beginning_of_month
          month_end = Date.current.end_of_month
          family.budgets.find_or_create_by!(start_date: month_start, end_date: month_end, user_id: nil) do |budget|
            budget.budgeted_spending = 4800
            budget.expected_income = 7200
            budget.currency = "USD"
          end
        end
    end
  end
end
