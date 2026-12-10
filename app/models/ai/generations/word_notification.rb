# Words the day's notification's advice rows the way the user's assistant
# would, from their memory, Goals' order, bills, and recent chats. Sure has
# decided each row and its numbers; DailyNotification::Wording keeps a line
# only when it carries them unchanged.
class Ai::Generations::WordNotification < Ai::Generation
  feature :notification_advice
  prompt "notification_advice"
  schema_name "notification_lines"

  # rows: [{ kind:, plain_words:, facts: }]; goals: names in Goals' order;
  # bills: [{ name:, next_due: }]; chat_messages: the user's latest, oldest first.
  def initialize(rows:, strategy:, other:, goals:, bills:, chat_messages:, family:, user:)
    super(family:, user:)
    @rows, @strategy, @other, @goals, @bills, @chat_messages = rows, strategy, other, goals, bills, chat_messages
  end

  def prompt_locals
    { rows: @rows, strategy: @strategy, other: @other, goals: @goals, bills: @bills, chat_messages: @chat_messages }
  end

  def schema
    {
      type: "object",
      properties: {
        lines: {
          type: "array",
          items: {
            type: "object",
            properties: {
              kind: { type: "string", enum: @rows.map { _1[:kind].to_s } },
              text: { type: "string" }
            },
            required: %w[kind text],
            additionalProperties: false
          }
        }
      },
      required: %w[lines],
      additionalProperties: false
    }
  end
end
