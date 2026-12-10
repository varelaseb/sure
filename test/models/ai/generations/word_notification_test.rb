require "test_helper"

class Ai::Generations::WordNotificationTest < ActiveSupport::TestCase
  setup do
    @generation = Ai::Generations::WordNotification.new(
      rows: [ { kind: "off_pace", plain_words: "Off pace: Slow down, 3 weeks behind", facts: { "verdict" => "Slow down", "weeks_behind" => 3 } } ],
      strategy: "Eating out is the first thing to cut.", other: "", goals: [ "Italy" ],
      bills: [ { name: "Rent", next_due: "2026-12-01" } ], chat_messages: [ "I want to eat in more" ],
      family: nil, user: nil
    )
  end

  test "answers only for the rows it was given" do
    assert_equal [ "off_pace" ], @generation.schema.dig(:properties, :lines, :items, :properties, :kind, :enum)
  end

  test "the prompt carries the rows, the memory, Goals' order, bills, and chats" do
    route = Ai::Route.new(feature: :notification_advice, model: AiTestHelper.test_config.models.first, prompt: "notification_advice")
    prompt = Ai::Prompt.for(:notification_advice, default: "notification_advice", route:, family: nil, locale: nil, locals: @generation.prompt_locals)

    [ "Off pace: Slow down, 3 weeks behind", "Eating out is the first thing to cut.", "GOALS, IN ORDER: Italy",
      "- Rent, 2026-12-01", "- I want to eat in more" ].each { |text| assert_includes prompt.input, text }
    assert_includes prompt.instructions, "Never write an amount"
  end
end
