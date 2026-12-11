module Prototype
  # Seeds deterministic threads and conversation messages for the SUR-128
  # phone chat-back prototype at /prototype/chat-back (development and test only).
  class ChatBackScript
    PROTOTYPE_EMAIL = "prototype-chat-back@example.com".freeze
    AI_MODEL = "prototype-chat-back".freeze

    THREADS = [
      {
        title: "December budget check",
        updated_ago: 12.minutes,
        messages: [
          {
            type: "UserMessage",
            content: "How is my December budget looking so far?",
            ago: 16.minutes
          },
          {
            type: "AssistantMessage",
            content: <<~MARKDOWN.strip,
              You have spent **$2,140** of your **$4,800** December budget (45% with 20 days left).

              - **Groceries:** $412 of $750
              - **Dining out:** $318 of $450 (tracking slightly fast)
              - **Utilities & bills:** $690 of $820

              Overall you are on pace to finish about **$320 under budget** if dining stays near $65/week.
            MARKDOWN
            ago: 15.minutes
          },
          {
            type: "UserMessage",
            content: "What is driving dining out this month?",
            ago: 13.minutes
          },
          {
            type: "AssistantMessage",
            content: "Three Rappi orders ($148 total) and two weekend dinners ($170) make up all of dining so far. Everything else is under pace.",
            ago: 12.minutes
          }
        ]
      },
      {
        title: "Categorize Rappi transactions",
        updated_ago: 2.hours,
        messages: [
          {
            type: "UserMessage",
            content: "Can you categorize my uncategorized Rappi transactions from last month?",
            ago: 125.minutes
          },
          {
            type: "AssistantMessage",
            content: "I reviewed 9 uncategorized Rappi charges totaling $246.40. Six are restaurant deliveries (Dining out) and three are Rappi Turbo orders (Groceries). Want me to apply a rule for future Rappi Turbo charges?",
            ago: 2.hours
          }
        ]
      },
      {
        title: "Davivienda payoff plan",
        updated_ago: 1.day,
        messages: [
          {
            type: "UserMessage",
            content: "Build a payoff plan for my Davivienda balance if I put $450/month toward it.",
            ago: 25.hours
          },
          {
            type: "AssistantMessage",
            content: "At $450/month, your $2,480 Davivienda balance will be paid off in 6 months (estimated interest $112). Increasing to $520/month cuts one month and saves $21 in interest.",
            ago: 1.day
          }
        ]
      }
    ].freeze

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
        ensure_subscription!(family)
        ensure_threads!(user)
        user
      end

      def ensure_threads!(user)
        now = Time.current

        THREADS.each do |spec|
          chat = user.chats.find_by(title: spec[:title])
          unless chat
            ts = now - spec[:updated_ago]
            chat = user.chats.create!(title: spec[:title], created_at: ts, updated_at: ts)
            seed_messages!(chat, spec[:messages], now)
            chat.update_columns(created_at: ts, updated_at: ts)
          end
        end

        user.chats.where(title: THREADS.map { |t| t[:title] }).order(created_at: :desc)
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
          ensure_subscription!(user.family)
          ensure_current_budget!(user.family)
          ensure_threads!(user)
          user
        end

        def seed_messages!(chat, message_specs, now)
          message_specs.each do |msg|
            ts = now - msg[:ago]
            klass = msg[:type] == "UserMessage" ? UserMessage : AssistantMessage
            # Insert directly so UserMessage#request_response_later never enqueues a real LLM job.
            klass.insert!({
              id: SecureRandom.uuid,
              chat_id: chat.id,
              type: msg[:type],
              content: msg[:content],
              ai_model: AI_MODEL,
              status: "complete",
              created_at: ts,
              updated_at: ts
            })
          end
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
            name: "Davivienda Visa",
            balance: 2480,
            currency: "USD",
            accountable: CreditCard.new,
            status: "active"
          )
          ensure_current_budget!(family)
        end

        def ensure_subscription!(family)
          return if family.subscription.present?

          family.create_subscription!(status: "active", stripe_id: "prototype_chat_back")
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
