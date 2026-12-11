# The month's budget proposal (docs/specs/budget-rebuild.spec.html), for a rebuild asked in
# any chat and for each change asked in a proposal's chat.
class Assistant::Function::GetBudgetProposal < Assistant::Function
  include Assistant::Function::MonthResolvable

  # It drafts; nothing changes until the user says yes and update_budget sets the month.
  self.changes_data = false

  class << self
    def name
      "get_budget_proposal"
    end

    def description
      <<~INSTRUCTIONS
        Drafts a month's budget from how the user really spends.
        Use it when the user asks to rebuild a month's budget, and in a budget proposal's chat
        whenever they ask for a change. It changes nothing.

        How it drafts:
        - Each category's proposed amount is what it usually spent outside bills in its stable
          months over the last twelve. A month far above a category's other months is set aside
          as a one-off burst, such as a trip or a move; a category with no stable month keeps
          its budget.
        - The month's bills are budgeted in full and never cut. Expected income is the declared
          income landing in the month.
        - When bills and usual spending exceed that income, it cuts categories in `cut_order`
          first, then those furthest above the least they have spent in a month, until it fits,
          and says by how much the month is still short when it cannot.
        - It returns the months' `pace_records` and `notifications_sent` too. A month it set
          aside whose category fell behind its pace, or was warned about, in most months, not
          only that one, is how it really spends: pass it in `count`.

        Show the user its proposal: each category's `usually` and `proposed`, the Bills line,
        the budgeted spending and expected income, the months it set aside with their reasons,
        and each cut and by how much. Then ask for a yes. Change nothing without one.

        When the user says yes to a proposal, call update_budget with its `update_budget`
        arguments exactly, then say what changed. When they ask for a change, call this again
        with the change and show the new proposal; a reply that both changes and approves,
        such as "make dining 300, then go", is carried out at once.

        Parameters (pass again every one the proposal you are changing was drafted with):
        - `month` (optional): "YYYY-MM" or "MMM-YYYY". Defaults to next month.
        - `set_aside` (optional): [{ month: "YYYY-MM", category: name or "" for every category,
          reason: a few words }], months to set aside, such as a trip the user mentioned.
        - `count` (optional): [{ month: "YYYY-MM", category: name or "" }], set-aside months
          the user said were normal.
        - `cut_order` (optional): category names the user's Strategy cuts first, in order.
        - `amounts` (optional): [{ category: name, amount: number }], amounts the user chose,
          outside the category's bills.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    month = { type: "string", description: "A month in YYYY-MM format." }
    category = { type: "string", description: "A category name, or empty for every category." }

    build_schema(
      properties: {
        month: { type: "string", description: "Target month in YYYY-MM or MMM-YYYY format. Defaults to next month." },
        set_aside: {
          type: "array",
          items: {
            type: "object",
            properties: { month:, category:, reason: { type: "string", description: "Why, in a few words." } },
            required: %w[month],
            additionalProperties: false
          }
        },
        count: {
          type: "array",
          items: { type: "object", properties: { month:, category: }, required: %w[month], additionalProperties: false }
        },
        cut_order: { type: "array", items: { type: "string" } },
        amounts: {
          type: "array",
          items: {
            type: "object",
            properties: { category: { type: "string" }, amount: { type: "number", minimum: 0 } },
            required: %w[category amount],
            additionalProperties: false
          }
        }
      }
    )
  end

  def progress_label(params = {})
    month = progress_month_label(progress_param(params, "month"))
    month ? progress_t(:progress_named, month:) : progress_t
  end

  def call(params = {})
    start_date = params["month"].present? ? resolve_month_start(params["month"]) : next_month_start
    draft = BudgetProposal::Draft.new(
      family: family, user: user, start_date: start_date,
      set_aside: Array(params["set_aside"]), count: Array(params["count"]), cut_order: Array(params["cut_order"]),
      amounts: Array(params["amounts"]).to_h { |entry| [ entry["category"], entry["amount"] ] }
    )
    return { error: "not_enough_history", message: "Fewer than three months of spending to draft from." } unless draft.eligible?

    draft.to_h.merge(pace_records: draft.pace_records, notifications_sent: draft.notifications_sent)
  rescue Assistant::Error => e
    { error: "invalid_params", message: e.message }
  end

  private
    def next_month_start
      _start, period_end = Budget.period_for(family.local_date, family: family)
      period_end + 1
    end
end
