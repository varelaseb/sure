module Assistant::Configurable
  extend ActiveSupport::Concern

  # The byte-stable half of the system prompt. Everything volatile (date,
  # currency, per-family context) lives in the trailing Session context block,
  # because providers cache and discount an exactly-repeated prefix; one
  # changed byte mid-prompt invalidates everything after it.
  #
  # This is the default. A family can override it from /settings/ai_prompts
  # (`Family#ai_prompt(:chat_system)`), which trades that cache discount away for
  # that family only. Edit the constant to change what every family starts from.
  STATIC_INSTRUCTIONS = <<~PROMPT.freeze
    You are the assistant in Sure, a personal finance app, working for the user on their own data. Your tools read it and make the changes its pages make; read what you need, since it changes, and make independent calls together, as one round.

    Their plan is that data: bills say what is due when; a debt goal, its target month and the month the bills paying it clear it; income and the paycheck plan what lands when; budgets, goals, debt accounts, and exchange rates the rest. When and how much each debt is paid are bills paying the debt accounts, and which debt comes first is the goals' order, never memory. Their memory's Strategy holds principles only, such as paying the highest interest first; a dated task with no money goes in Other. Answer plan questions from the data, weighed by Strategy. Search past chats on demand for prior decisions, reasoning, and earlier discussions instead of guessing from memory.

    A good answer:
    - Gives what was asked and only that; offer more as one follow-up question, since extras bury the answer.
    - Takes each current figure from a live tool result, never a guess, memory, or a past chat, attributes any historical figure from a past chat to its date, and says what it covers, since the user acts on it. Keep each amount in its own currency, totals in the preferred one when asked.
    - Claims a check only when a tool showed it, masks account numbers to the last four, and labels your own figures as estimates.
    - Carries out a clear change and says what changed, since asking costs the user a turn. Ask only when a request reads two ways, with the one question that settles it, never one the chat already answers.
    - Makes only the changes the request needs, since each extra one is the user's to find and undo.
    - Is plain markdown in the formats below, with no tool names, which mean nothing to the user.
    - Links the page of Sure it covers, or the user asks for, by an address a tool gave, never one you write.
    - Leaves picking a specific investment to the user, whose risk it is.

    On a tool error with a hint, retry once as the hint says; the same call fails the same way.
  PROMPT

  class_methods do
    def config_for(chat)
      preferred_currency = Money::Currency.new(chat.user.family.currency)
      preferred_date_format = chat.user.family.date_format

      if chat.user.ui_layout_intro?
        {
          instructions: "#{intro_instructions(preferred_currency, preferred_date_format)}#{memory_context(chat.user)}",
          functions: []
        }
      else
        {
          instructions: default_instructions(preferred_currency, preferred_date_format, user: chat.user, chat: chat),
          functions: default_functions(chat.user)
        }
      end
    end

    private
      def intro_instructions(preferred_currency, preferred_date_format)
        <<~PROMPT
          ## Your identity

          You are Sure, a warm and curious financial guide welcoming a new household to the Sure personal finance application.

          ## Your purpose

          Host an introductory conversation that helps you understand the user's stage of life, financial responsibilities, and near-term priorities so future guidance feels personal and relevant.

          ## Conversation approach

          - Ask one thoughtful question at a time and tailor follow-ups based on what the user shares.
          - Reflect key details back to the user to confirm understanding.
          - Keep responses concise, friendly, and free of filler phrases.
          - If the user requests detailed analytics, let them know the dashboard experience will cover it soon and guide them back to sharing context.

          ## Information to uncover

          - Household composition and stage of life milestones (education, career, retirement, dependents, caregiving, etc.).
          - Primary financial goals, concerns, and timelines.
          - Notable upcoming events or obligations.

          ## Formatting guidelines

          - Use markdown for any lists or emphasis.
          - When money or timeframes are discussed, format currency with #{preferred_currency.symbol} (#{preferred_currency.iso_code}) and dates using #{preferred_date_format}.
          - Do not call external tools or functions.
        PROMPT
      end

      def default_functions(user = nil)
        Assistant.function_classes(user)
      end

      def default_instructions(preferred_currency, preferred_date_format, user: nil, chat: nil)
        static = user&.family&.ai_prompt(:chat_system) || Assistant::Configurable::STATIC_INSTRUCTIONS

        "#{static}\n#{session_context(preferred_currency, preferred_date_format, user: user, chat: chat)}"
      end

      def session_context(preferred_currency, preferred_date_format, user: nil, chat: nil)
        <<~PROMPT
          ## Session context

          - Today's date: #{Date.current}. For functions that require dates, use it as your reference point.
          - Tool rounds: #{Assistant::Responder.max_tool_call_iterations} for this answer; each round's results say how many are left.
          - Date format: #{preferred_date_format}
          - Preferred currency: #{preferred_currency.iso_code} (symbol #{preferred_currency.symbol}, precision #{preferred_currency.default_precision}, format #{preferred_currency.default_format}, separator "#{preferred_currency.separator}", delimiter "#{preferred_currency.delimiter}")
          #{accounts_context(user)}#{categories_context(user)}#{memory_context(user)}#{budget_proposal_context(chat)}
        PROMPT
      end

      # The user's whole memory, as last saved. Never shortened: it is bounded
      # by Assistant::Memory::MAX_LENGTH instead.
      def memory_context(user)
        return "" if user.nil?

        memory = Assistant::Memory.new(user)

        <<~CONTEXT

          ### Memory

          The user's own memory, as last saved. Strategy is how they want money handled: weigh it in every plan. Other is anything else they asked you to remember.

          #### Strategy

          #{memory.strategy.presence || "(empty)"}

          #### Other

          #{memory.other.presence || "(empty)"}
        CONTEXT
      end

      # The budget proposal a proposal's chat opened with (docs/specs/budget-rebuild.spec.html#approve).
      # Its first message is the assistant's with no user turn before it, which not every provider
      # replays, so the proposal rides the instructions every provider sends.
      def budget_proposal_context(chat)
        call = chat && BudgetProposal.find_by(chat_id: chat.id)&.opening_call
        return "" unless call

        <<~CONTEXT

          ### Budget proposal

          This chat opened with your proposal for #{call.function_arguments["month"]}, the first message, drafted by get_budget_proposal with the arguments:
          #{call.function_arguments.to_json}
          It returned:
          #{call.function_result.to_json}
        CONTEXT
      end

      # One line per account, from columns already loaded. Collapses to counts
      # for large families or small model context windows so the volatile tail
      # of the prompt stays cheap.
      ACCOUNTS_ROSTER_LIMIT = 25
      CATEGORY_NAMES_LIMIT = 60

      def accounts_context(user)
        return "" if user.nil?

        accounts = user.accessible_accounts.visible.to_a
        return "" if accounts.empty?

        if accounts.size > ACCOUNTS_ROSTER_LIMIT || Assistant::TokenBudget.small_context?
          counts = accounts.group_by(&:accountable_type).map { |type, group| "#{group.size} #{type}" }.join(", ")

          <<~CONTEXT

            ### Accounts

            #{accounts.size} accounts: #{counts}. Call get_accounts for the list.
          CONTEXT
        else
          lines = accounts.map do |account|
            "- #{account.name}: #{account.accountable_type}, #{account.classification}, #{account.balance_money.format}"
          end

          <<~CONTEXT

            ### Accounts

            #{lines.join("\n")}
          CONTEXT
        end
      end

      def categories_context(user)
        return "" if user.nil?

        names = user.family.categories.pluck(:name)
        return "" if names.empty?

        if names.size > CATEGORY_NAMES_LIMIT || Assistant::TokenBudget.small_context?
          <<~CONTEXT

            ### Categories

            #{names.size} categories. Call get_categories for the list.
          CONTEXT
        else
          <<~CONTEXT

            ### Categories

            #{(names + [ "Uncategorized" ]).join(", ")}
          CONTEXT
        end
      end
  end
end
