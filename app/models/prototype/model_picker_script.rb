# frozen_string_literal: true

module Prototype
  # Seeded fixture household, conversation, and sample model catalog for the
  # Round 1 SUR-148 model picker prototype at /prototype/model-picker (dev/test only).
  class ModelPickerScript
    PROTOTYPE_EMAIL = "prototype-model-picker@example.com".freeze
    CHAT_TITLE = "Monthly spending check-in".freeze
    USER_PROMPT = "How is my spending pacing this month compared to my budget?".freeze
    ASSISTANT_REPLY = <<~MARKDOWN.strip.freeze
      You are pacing cleanly for the month across your linked accounts:

      - **Spent so far:** $1,840 of $4,800 budgeted (38%)
      - **Checking balance:** $6,420
      - **High-Yield Savings:** $18,500
      - **Sapphire Card:** $1,240 current balance

      Groceries and dining are both under pace, with no upcoming bill pinch before your next paycheck.
    MARKDOWN

    DEFAULT_SELECTED_FAMILY = "gemini-4-neon".freeze
    DEFAULT_SELECTED_TIER = "high".freeze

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

      def load_chat!(user)
        chat = user.chats.find_by(title: CHAT_TITLE)
        if chat && chat.conversation_messages.count >= 2
          user.update_columns(last_viewed_chat_id: chat.id)
          return chat
        end

        chat&.destroy!
        chat = user.chats.create!(title: CHAT_TITLE)

        # Insert directly so UserMessage callbacks do not enqueue a live LLM job.
        UserMessage.insert!({
          id: SecureRandom.uuid,
          chat_id: chat.id,
          type: "UserMessage",
          content: USER_PROMPT,
          ai_model: "gemini-4-neon-high",
          status: "complete",
          created_at: 2.minutes.ago,
          updated_at: 2.minutes.ago
        })

        AssistantMessage.insert!({
          id: SecureRandom.uuid,
          chat_id: chat.id,
          type: "AssistantMessage",
          content: ASSISTANT_REPLY,
          ai_model: "gemini-4-neon-high",
          status: "complete",
          created_at: 1.minute.ago,
          updated_at: 1.minute.ago
        })

        user.update_columns(last_viewed_chat_id: chat.id)
        chat
      end

      def sample_catalog
        groups = [
          Assistant::ModelPickerCatalog::Group.new(
            key: "antigravity",
            label: "Antigravity",
            families: [
              build_family(
                slug: "gemini-4-neon",
                label: "Gemini 4 Neon",
                provider_key: "antigravity",
                provider_label: "Antigravity",
                tiers: %w[low medium high xhigh],
                default_tier: "high"
              ),
              build_family(
                slug: "gemini-4-carbon",
                label: "Gemini 4 Carbon",
                provider_key: "antigravity",
                provider_label: "Antigravity",
                tiers: %w[low medium high],
                default_tier: "high"
              ),
              build_family(
                slug: "gemini-4-hydrogen",
                label: "Gemini 4 Hydrogen",
                provider_key: "antigravity",
                provider_label: "Antigravity",
                tiers: %w[low medium high xhigh],
                default_tier: "high"
              ),
              build_family(
                slug: "gemini-3-flash",
                label: "Gemini 3 Flash",
                provider_key: "antigravity",
                provider_label: "Antigravity",
                tiers: []
              )
            ]
          ),
          Assistant::ModelPickerCatalog::Group.new(
            key: "anthropic",
            label: "Anthropic",
            families: [
              build_family(
                slug: "claude-opus-5-5",
                label: "Claude Opus 5.5",
                provider_key: "anthropic",
                provider_label: "Anthropic",
                tiers: %w[low medium high],
                default_tier: "high",
                default: true
              ),
              build_family(
                slug: "claude-sonnet-5-5",
                label: "Claude Sonnet 5.5",
                provider_key: "anthropic",
                provider_label: "Anthropic",
                tiers: %w[low medium high],
                default_tier: "high"
              )
            ]
          ),
          Assistant::ModelPickerCatalog::Group.new(
            key: "openai",
            label: "OpenAI",
            families: [
              build_family(
                slug: "gpt-6-2-astra",
                label: "GPT-6.2 Astra",
                provider_key: "openai",
                provider_label: "OpenAI",
                tiers: []
              ),
              build_family(
                slug: "gpt-6-luna",
                label: "GPT-6 Luna",
                provider_key: "openai",
                provider_label: "OpenAI",
                tiers: []
              )
            ]
          )
        ]

        Assistant::ModelPickerCatalog.new(
          groups: groups,
          selected_family_slug: DEFAULT_SELECTED_FAMILY,
          selected_tier_key: DEFAULT_SELECTED_TIER
        )
      end

      private
        def build_family(slug:, label:, provider_key:, provider_label:, tiers:, default_tier: nil, default: false)
          model_ids = if tiers.any?
            tiers.each_with_object({}) { |tier, map| map[tier] = "#{slug}-#{tier}" }
          else
            { "base" => slug }
          end

          Assistant::ModelPickerCatalog::Family.new(
            slug: slug,
            label: label,
            provider_key: provider_key,
            provider_label: provider_label,
            tiers: tiers,
            default_tier: default_tier,
            default: default,
            model_ids: model_ids
          )
        end

        def ensure_user_ready!(user)
          user.update!(
            ai_enabled: true,
            show_sidebar: true,
            show_ai_sidebar: true,
            ui_layout: "dashboard",
            onboarded_at: user.onboarded_at || 1.week.ago
          )
          ensure_current_budget!(user.family)
          user
        end

        def seed_household!(family, user)
          family.accounts.create!(
            owner: user,
            name: "Checking",
            balance: 6420,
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
