require "test_helper"

class Assistant::HistoryCompactorTest < ActiveSupport::TestCase
  Group = Assistant::HistoryCompactor::Group

  setup do
    @chat = chats(:two)
    @start = Time.zone.parse("2026-01-01 12:00:00")
    @prompts = []
    @summarize = ->(prompt, instructions) do
      @prompts << prompt
      assert_equal Assistant::HistoryCompactor::INSTRUCTIONS, instructions
      "summary #{@prompts.size}"
    end
  end

  test "sends every turn word for word while the chat fits" do
    groups = turns("How much do I owe Ana?", "You owe Ana $1,250.", "Thanks")

    result = compact(groups, max_tokens: 10_000)

    assert_equal groups.flat_map(&:messages), result
    assert_empty @prompts
    assert_nil @chat.reload.history_summary
  end

  test "folds the oldest turns into a kept summary sent ahead of the newest turns" do
    groups = turns("How much do I owe Ana?", "You owe Ana $1,250 on the car loan.", *padding(8), "And Ana's rate?")

    result = compact(groups, max_tokens: 200)

    assert_equal 1, @prompts.size
    assert_includes @prompts.first, "You owe Ana $1,250 on the car loan."
    assert_equal Assistant::HistoryCompactor.summary_message("summary 1"), result.first
    assert_equal({ role: "user", content: "And Ana's rate?" }, result.last)

    folded = groups.select { |group| @prompts.first.include?(group.messages.first[:content]) }
    kept = groups - folded
    assert_equal kept.flat_map(&:messages), result.drop(1), "the newest turns go word for word"
    assert_equal "summary 1", @chat.reload.history_summary
    assert_equal folded.last.at, @chat.history_summary_through
  end

  test "a short follow-up after a fold writes no new summary" do
    groups = turns("How much do I owe Ana?", "You owe Ana $1,250.", *padding(8), "And Ana's rate?")
    compact(groups, max_tokens: 200)

    result = compact(groups + turns("Thanks", "Welcome", from: groups.size), max_tokens: 200)

    assert_equal 1, @prompts.size
    assert_equal Assistant::HistoryCompactor.summary_message("summary 1"), result.first
    assert_equal "Welcome", result.last[:content]
  end

  test "folds only turns newer than the summary into it" do
    groups = turns("How much do I owe Ana?", "You owe Ana $1,250.", *padding(8), "And Ana's rate?")
    compact(groups, max_tokens: 200)
    through = @chat.reload.history_summary_through

    more = groups + turns(*padding(8, "b"), from: groups.size)
    compact(more, max_tokens: 200)

    assert_equal 2, @prompts.size
    assert_includes @prompts.last, "Summary so far:\nsummary 1"
    more.select { |group| group.at <= through }.each do |group|
      assert_not_includes @prompts.last, group.messages.first[:content]
    end
    assert_equal "summary 2", @chat.reload.history_summary
  end

  test "a tool call and its result fall out together" do
    tool_turn = Group.new(at: @start + 1.second, messages: [
      { role: "assistant", content: "", tool_calls: [ { id: "call_1", type: "function", function: { name: "get_loans", arguments: "{}" } } ] },
      { role: "tool", tool_call_id: "call_1", content: { balance: 1250 }.to_json }
    ])
    groups = [ turns("How much do I owe Ana?").first, tool_turn, *turns(*padding(8), "And her rate?", from: 2) ]

    result = compact(groups, max_tokens: 200)

    assert_includes @prompts.first, "Assistant called get_loans({})"
    assert_includes @prompts.first, "Tool result: {\"balance\":1250}"
    assert_not result.any? { |message| message[:role] == "tool" || message[:tool_calls] }
  end

  test "a long chat folds in batches that each fit the budget" do
    groups = turns(*padding(30), "Last question?")

    compact(groups, max_tokens: 200)

    assert_operator @prompts.size, :>, 1
    assert @prompts.all? { |prompt| Assistant::TokenEstimator.estimate(prompt) < 200 * 2 }
    assert_equal "summary #{@prompts.size}", @chat.reload.history_summary
  end

  test "a summary over its share is folded alone again, so the next turns fit beside it" do
    long = "Ana is owed $1,250 on the car loan. " * 40
    summaries = [ long, "Owe Ana $1,250 on the car loan." ]
    summarize = ->(prompt, _instructions) do
      @prompts << prompt
      summaries.shift || "summary #{@prompts.size}"
    end
    groups = turns("How much do I owe Ana?", "You owe Ana $1,250 on the car loan.", *padding(8), "And Ana's rate?")

    result = Assistant::HistoryCompactor.new(chat: @chat, groups:, max_tokens: 200, summarize:).call

    assert_equal 2, @prompts.size
    assert_match(/Keep the whole summary under \d+ words\./, @prompts.first)
    assert_includes @prompts.last, "Summary so far:\n#{long.strip}"
    assert_includes @prompts.last, "New turns:\n(none)"
    assert_equal "Owe Ana $1,250 on the car loan.", @chat.reload.history_summary
    assert_operator Assistant::TokenEstimator.estimate(result), :<=, 200

    follow_up = groups + turns("Thanks", "Welcome", from: groups.size)
    Assistant::HistoryCompactor.new(chat: @chat, groups: follow_up, max_tokens: 200, summarize:).call
    assert_equal 2, @prompts.size, "a short follow-up writes no new summary"
  end

  test "a summary that stays over its share is not kept" do
    groups = turns("How much do I owe Ana?", *padding(9), "And Ana's rate?")
    verbose = ->(_prompt, _instructions) { "Ana is owed $1,250 on the car loan. " * 40 }

    assert_difference -> { DebugLogEntry.where(source: "assistant.history_compactor").count }, 1 do
      @result = Assistant::HistoryCompactor.new(chat: @chat, groups:, max_tokens: 200, summarize: verbose).call
    end

    assert_nil @chat.reload.history_summary
    assert_operator Assistant::TokenEstimator.estimate(@result), :<=, 200
  end

  test "a failed fold keeps no summary and sends the turns that fit" do
    groups = turns("How much do I owe Ana?", *padding(9), "And Ana's rate?")
    failing = ->(_prompt, _instructions) { raise IOError, "down" }

    assert_difference -> { DebugLogEntry.where(source: "assistant.history_compactor").count }, 1 do
      @result = Assistant::HistoryCompactor.new(chat: @chat, groups:, max_tokens: 200, summarize: failing).call
    end

    assert_nil @chat.reload.history_summary
    assert_equal({ role: "user", content: "And Ana's rate?" }, @result.last)
    assert_not_includes @result, { role: "user", content: "How much do I owe Ana?" }
  end

  private
    def compact(groups, max_tokens:)
      Assistant::HistoryCompactor.new(chat: @chat, groups:, max_tokens:, summarize: @summarize).call
    end

    def turns(*contents, from: 0)
      contents.each_with_index.map do |content, index|
        position = from + index
        Group.new(at: @start + position.seconds, messages: [ { role: position.even? ? "user" : "assistant", content: content } ])
      end
    end

    def padding(count, tag = "a")
      Array.new(count) { |index| "Turn #{tag}#{index} about groceries and the monthly budget." }
    end
end
