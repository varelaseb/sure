# Fits a chat's history to the model's history budget (docs/specs/assistant.spec.html#compaction).
# While every turn fits, all are sent word for word. Once they do not, the oldest turns are folded
# into the summary kept on the chat, and the summary goes ahead of the newest turns. Each turn is
# folded once: only turns newer than the summary's end are ever read again.
#
# A group is one chat message with the OpenAI-shaped messages it renders to, so an assistant
# message's tool calls and their results always move together.
class Assistant::HistoryCompactor
  Group = Data.define(:at, :messages)

  # The summary may take up to this share of the budget.
  SUMMARY_SHARE = 0.25
  # Times a summary over its share is folded alone again before the fold fails.
  SHRINK_ATTEMPTS = 2
  # Characters a word takes in the estimate, its space included, to ask for the share in words.
  CHARS_PER_WORD = 6
  # A fold keeps newest turns up to this share of what the summary leaves, so the next turns
  # fit beside them without folding again on every request.
  KEPT_SHARE = 0.5

  INSTRUCTIONS = <<~TEXT.freeze
    You keep the running summary of a chat between a user and their finance assistant.
    Fold the new turns into the summary so far and return the whole updated summary.
    Keep every figure, amount, date, account, person, name, and decision exactly as written,
    and what was asked, answered, and looked up. Write terse notes, no preamble.
  TEXT

  # summarize: called with (prompt, instructions), returns the summary text.
  def initialize(chat:, groups:, max_tokens:, summarize:)
    @chat = chat
    @groups = groups
    @max_tokens = max_tokens.to_i
    @summarize = summarize
  end

  def call
    pending = groups.select { |group| summarized_through.nil? || group.at > summarized_through }
    return render(pending) if fits?(pending) || pending.size < 2

    kept = newest_within(pending, ((max_tokens * (1 - SUMMARY_SHARE)) * KEPT_SHARE).floor)
    fold(pending.first(pending.size - kept.size))
    render(kept)
  end

  def self.summary_message(summary)
    { role: "system", content: "Summary of the earlier part of this chat:\n#{summary}" }
  end

  private
    attr_reader :chat, :groups, :max_tokens, :summarize

    def summarized_through = chat.history_summary_through

    def render(kept)
      summary = chat.history_summary.presence
      [ (self.class.summary_message(summary) if summary), *kept.flat_map(&:messages) ].compact
    end

    def fits?(pending)
      tokens(pending) + summary_tokens <= max_tokens
    end

    def summary_tokens
      chat.history_summary.present? ? tokens_of_summary(chat.history_summary) : 0
    end

    def tokens_of_summary(summary) = Assistant::TokenEstimator.estimate(self.class.summary_message(summary))

    def summary_limit = (max_tokens * SUMMARY_SHARE).floor

    # The summary's share in words, after the header its message carries.
    def summary_words
      text_tokens = summary_limit - tokens_of_summary("")
      [ (text_tokens * Assistant::TokenEstimator::CHARS_PER_TOKEN / Assistant::TokenEstimator::SAFETY_FACTOR / CHARS_PER_WORD).floor, 1 ].max
    end

    def tokens(groups) = groups.sum { |group| Assistant::TokenEstimator.estimate(group.messages) }

    # The newest group always stays: it holds the question being answered.
    def newest_within(pending, budget)
      kept = []
      total = 0
      pending.reverse_each do |group|
        group_tokens = tokens([ group ])
        break if kept.any? && total + group_tokens > budget

        kept.unshift(group)
        total += group_tokens
      end
      kept
    end

    # Folds in batches that each fit the budget, so a long chat folding for the first time never
    # sends the model more than it can read. Each batch is saved as it lands. A failed fold stops
    # there: the turns it held are left out of this request and folded on the next.
    def fold(fallen)
      batches(fallen).each do |batch|
        summary = within_share(request_summary(chat.history_summary, batch.flat_map(&:messages)))
        chat.update!(history_summary: summary, history_summary_through: batch.last.at)
      end
    rescue => e
      DebugLogEntry.capture(
        category: "assistant",
        level: "warn",
        message: "Chat history summary failed: #{e.class}: #{e.message}",
        source: "assistant.history_compactor",
        metadata: { chat_id: chat.id },
        family: chat.user&.family
      )
    end

    def batches(fallen)
      fallen.each_with_object([]) do |group, batches|
        if batches.empty? || tokens(batches.last + [ group ]) > max_tokens
          batches << [ group ]
        else
          batches.last << group
        end
      end
    end

    def request_summary(summary_so_far, messages)
      summary = summarize.call(fold_prompt(summary_so_far, messages), INSTRUCTIONS).to_s.strip
      raise "empty summary" if summary.blank?

      summary
    end

    # A summary over its share is folded alone again, so it never outgrows the budget and every
    # later request still fits beside it.
    def within_share(summary)
      SHRINK_ATTEMPTS.times do
        return summary if tokens_of_summary(summary) <= summary_limit

        summary = request_summary(summary, [])
      end
      raise "summary over its #{summary_limit}-token share" if tokens_of_summary(summary) > summary_limit

      summary
    end

    def fold_prompt(summary_so_far, messages)
      <<~TEXT
        Summary so far:
        #{summary_so_far.presence || "(none)"}

        New turns:
        #{messages.any? ? messages.map { |message| transcript_line(message) }.join("\n") : "(none)"}

        Keep the whole summary under #{summary_words} words.
      TEXT
    end

    def transcript_line(message)
      case message[:role].to_s
      when "tool"
        "Tool result: #{message[:content]}"
      when "assistant"
        calls = Array(message[:tool_calls]).map do |call|
          "Assistant called #{call.dig(:function, :name)}(#{call.dig(:function, :arguments)})"
        end
        [ ("Assistant: #{message[:content]}" if message[:content].present?), *calls ].compact.join("\n")
      else
        "#{message[:role].to_s.capitalize}: #{message[:content]}"
      end
    end
end
