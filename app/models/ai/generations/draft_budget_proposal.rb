# The assistant's judgement in the month's budget proposal (docs/specs/budget-rebuild.spec.html):
# which months were one-off bursts, read from the spending, its pace records, the notifications
# sent, and the owner's memory, and which
# categories his Strategy cuts first. Sure does the arithmetic (BudgetProposal::Draft).
class Ai::Generations::DraftBudgetProposal < Ai::Generation
  feature :budget_proposal
  prompt "budget_proposal"
  schema_name "budget_proposal_choices"

  # categories: [{ category:, months: { "YYYY-MM" => amount }, bursts: ["YYYY-MM"] }]
  # pace: BudgetProposal::Draft#pace_records; notifications: BudgetProposal::Draft#notifications_sent
  def initialize(month:, categories:, strategy:, other:, family:, user:, pace: [], notifications: [])
    super(family:, user:)
    @month, @categories, @pace, @notifications, @strategy, @other = month, categories, pace, notifications, strategy, other
  end

  def prompt_locals
    { month: @month, categories: @categories, pace: @pace, notifications: @notifications, strategy: @strategy, other: @other }
  end

  def schema
    names = @categories.map { |category| category[:category] }
    months = @categories.flat_map { |category| category[:months].keys }.uniq.sort
    month_of = ->(description) { string(months, description) }
    category_of = string(names.any? ? names + [ "" ] : [], "A category name, or empty for every category")

    {
      type: "object",
      properties: {
        set_aside: {
          type: "array",
          items: {
            type: "object",
            properties: {
              month: month_of.("A month that was a one-off burst"),
              category: category_of,
              reason: { type: "string", description: "Why, in a few words, such as the trip" }
            },
            required: %w[month category reason],
            additionalProperties: false
          }
        },
        count: {
          type: "array",
          items: {
            type: "object",
            properties: { month: month_of.("A month marked as a burst that was normal"), category: category_of },
            required: %w[month category],
            additionalProperties: false
          }
        },
        cut_order: {
          type: "array",
          items: {
            type: "object",
            properties: { category: string(names, "A category the Strategy cuts, first to last") },
            required: %w[category],
            additionalProperties: false
          }
        }
      },
      required: %w[set_aside count cut_order],
      additionalProperties: false
    }
  end

  private
    # An empty enum is invalid JSON Schema, so a list with nothing to name takes any string.
    def string(values, description)
      values.any? ? { type: "string", enum: values, description: } : { type: "string", description: }
    end
end
