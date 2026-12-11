module Prototype
  # Scripted playback of the SUR-126 categorize-all-uncategorized-transactions case for
  # /prototype/reply-status (development and test only). Feeds the same AssistantMessage
  # progress/text/finish methods and partials the real responder uses; only the event source
  # and fixture household are synthetic.
  class ReplyStatusScript
    PROTOTYPE_EMAIL = "prototype-reply-status@example.com".freeze
    CHAT_TITLE = "Categorize uncategorized transactions".freeze
    USER_PROMPT = "Categorize all my uncategorized transactions".freeze
    AI_MODEL = "prototype-reply-status".freeze

    MID_REPLY_TEXT = "Previews look clean. Applying all seven.".freeze
    FINAL_REPLY_TEXT = ("\n\n" + <<~MARKDOWN.strip).freeze
      Done: created and applied 7 merchant rules covering 164 transactions.

      - **Rappi** to Dining (23 transactions)
      - **Uber** to Transport (19 transactions)
      - **Exito** to Groceries (31 transactions)
      - **Carulla** to Groceries (28 transactions)
      - **Spotify** to Subscriptions (12 transactions)
      - **Netflix** to Subscriptions (12 transactions)
      - **Farmatodo** to Health (39 transactions)

      247 one-off transactions are still uncategorized if you want to review them next.
    MARKDOWN

    Step = Data.define(:delay_ms, :progress, :text, :finish, :phase)

    STEPS = [
      Step.new(delay_ms: 2000, progress: "Planning how to group uncategorized transactions by merchant", text: nil, finish: false, phase: "thinking"),
      Step.new(delay_ms: 2400, progress: "Looking at uncategorized transactions", text: nil, finish: false, phase: "steps"),
      Step.new(delay_ms: 2600, progress: "Checking which merchants already have rules", text: nil, finish: false, phase: "steps"),
      Step.new(delay_ms: 2400, progress: "Previewing rules for 7 frequent merchants", text: nil, finish: false, phase: "steps"),
      Step.new(delay_ms: 2200, progress: "Writing", text: nil, finish: false, phase: "writing"),
      Step.new(delay_ms: 1800, progress: "Creating a rule for Rappi", text: MID_REPLY_TEXT, finish: false, phase: "after-words"),
      Step.new(delay_ms: 2800, progress: "Applying the rule to 23 transactions", text: nil, finish: false, phase: "after-words"),
      Step.new(delay_ms: 2600, progress: "Creating a rule for Uber", text: nil, finish: false, phase: "after-words"),
      Step.new(delay_ms: 2400, progress: "Applying the rule to 19 transactions", text: nil, finish: false, phase: "after-words"),
      Step.new(delay_ms: 2600, progress: "Checking remaining merchants with fewer transactions", text: nil, finish: false, phase: "after-words"),
      Step.new(delay_ms: 2600, progress: "Creating a rule for Exito", text: nil, finish: false, phase: "after-words"),
      Step.new(delay_ms: 2600, progress: "Applying the rule to 31 transactions", text: nil, finish: false, phase: "after-words"),
      Step.new(delay_ms: 2200, progress: "Writing", text: nil, finish: false, phase: "writing-end"),
      Step.new(delay_ms: 2200, progress: nil, text: FINAL_REPLY_TEXT, finish: true, phase: "complete")
    ].freeze

    Result = Data.define(:step, :ended_steps, :replace_message)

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
        # Insert directly so UserMessage#request_response_later does not enqueue a real LLM job or a second bubble.
        UserMessage.insert!({
          id: SecureRandom.uuid,
          chat_id: chat.id,
          type: "UserMessage",
          content: USER_PROMPT,
          ai_model: AI_MODEL,
          status: "complete",
          created_at: 2.seconds.ago,
          updated_at: 2.seconds.ago
        })
        assistant_message = chat.messages.create!(
          type: "AssistantMessage",
          content: "",
          ai_model: AI_MODEL,
          status: :pending,
          progress: I18n.t("chats.thinking")
        )
        user.update_columns(last_viewed_chat_id: chat.id)
        [ chat, assistant_message ]
      end

      def apply_step!(assistant_message:, index:, direction:)
        step = STEPS.fetch(index)
        replace_message = false

        if step.finish
          assistant_message.stream_text!(step.text) if step.text.present?
          assistant_message.finish!
          replace_message = true
        elsif step.text.present?
          assistant_message.stream_text!(step.text, progress: step.progress)
          replace_message = true
        else
          assistant_message.report_progress!(step.progress)
        end

        ended = direction == "steps" ? ended_steps_before(index) : []
        Result.new(step: step, ended_steps: ended, replace_message: replace_message)
      end

      def delays_ms
        STEPS.map(&:delay_ms)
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

        def ended_steps_before(index)
          steps = [ I18n.t("chats.thinking") ]
          STEPS.first(index).each do |prior|
            steps << prior.progress if prior.progress.present?
          end
          steps
        end
    end
  end
end
