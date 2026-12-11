class Assistant::Function::SearchPastChats < Assistant::Function
  self.changes_data = false

  class << self
    def name
      "search_past_chats"
    end

    def description
      <<~DESC
        Search the user's own past chats for prior decisions, reasoning, trade-offs, and earlier discussions.

        Two-step progressive recall:
        - Pass `query` to rank matching past chats by relevance (with gentle recency preference), or omit `query` (optionally with `after`/`before` YYYY-MM-DD dates) to browse recent past chats.
        - Returns compact thread cards with title, dates, a `url` link you can cite so the user can open that chat in Sure, and short dated excerpts from matching turns.
        - Follow up with `read_past_chat` only when the returned excerpts are not enough to answer.

        Past chats hold dated historical context and prior reasoning ONLY, never current balances, bills, transactions, or totals. Call live tools for any current financial figures, and attribute any historical figure from a past chat to its date.
      DESC
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      properties: {
        query: {
          type: "string",
          description: "Topic, phrase, merchant, or keywords to search across past chat titles and turns. Supports quoted phrases, OR, and -exclusions. Omit to list recent past chats."
        },
        after: {
          type: "string",
          description: "Optional inclusive start date filter in YYYY-MM-DD format."
        },
        before: {
          type: "string",
          description: "Optional inclusive end date filter in YYYY-MM-DD format."
        },
        limit: {
          type: "integer",
          minimum: 1,
          description: "Optional maximum number of past chats to return (clamped to the context window budget)."
        },
        sort: {
          type: "string",
          enum: %w[relevance recent],
          description: "Result ordering when query is provided: 'relevance' (default, with gentle recency preference) or 'recent'."
        }
      }
    )
  end

  def progress_label(params = {})
    raw_query = progress_param(params, "query")
    return progress_t(:progress_recent) if raw_query.blank?

    query = progress_text(raw_query)
    query ? progress_t(:progress_named, name: query) : progress_t
  end

  def call(params = {})
    Assistant::ChatSearch.new(user, exclude_chat_id: chat&.id).search(
      query: params["query"],
      after: params["after"],
      before: params["before"],
      limit: params["limit"],
      sort: params["sort"]
    )
  end
end
