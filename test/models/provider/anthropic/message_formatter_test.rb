require "test_helper"
require "ostruct"

class Provider::Anthropic::MessageFormatterTest < ActiveSupport::TestCase
  test "builds a single user turn from prompt alone" do
    formatter = Provider::Anthropic::MessageFormatter.new(prompt: "hi")

    messages = formatter.build

    assert_equal 1, messages.size
    assert_equal({ role: "user", content: "hi" }, messages.first)
  end

  test "skips empty content from history" do
    history = [ { role: "user", content: "" }, { role: "user", content: "next" } ]

    messages = Provider::Anthropic::MessageFormatter.new(prompt: "next", messages: history).build

    assert_equal [ { role: "user", content: "next" } ], messages
  end

  test "renders text-only assistant history with no tool calls" do
    history = [
      { role: "user", content: "first question" },
      { role: "assistant", content: "first answer" },
      { role: "user", content: "second question" }
    ]

    messages = Provider::Anthropic::MessageFormatter.new(prompt: "second question", messages: history).build

    assert_equal({ role: "user", content: "first question" }, messages[0])
    assert_equal "assistant", messages[1][:role]
    assert_equal [ { type: "text", text: "first answer" } ], messages[1][:content]
    assert_equal({ role: "user", content: "second question" }, messages[2])
    assert_equal 3, messages.size, "the prompt is the history's last turn, not added again"
  end

  test "renders assistant tool_call history with paired tool_result turn" do
    history = [
      { role: "user", content: "net worth?" },
      tool_call_message("Your net worth is $12,345.", [ [ "toolu_1", "get_net_worth", { "currency" => "USD" } ] ]),
      { role: "tool", tool_call_id: "toolu_1", content: { "amount" => 12345, "currency" => "USD" }.to_json },
      { role: "user", content: "anything else?" }
    ]

    messages = Provider::Anthropic::MessageFormatter.new(prompt: "anything else?", messages: history).build

    assert_equal({ role: "user", content: "net worth?" }, messages[0])
    assert_equal "assistant", messages[1][:role]
    assert_equal "tool_use", messages[1][:content].first[:type]
    assert_equal "toolu_1", messages[1][:content].first[:id]
    assert_equal "get_net_worth", messages[1][:content].first[:name]
    assert_equal({ "currency" => "USD" }, messages[1][:content].first[:input])
    assert_equal "text", messages[1][:content].last[:type]

    assert_equal "user", messages[2][:role]
    assert_equal "tool_result", messages[2][:content].first[:type]
    assert_equal "toolu_1", messages[2][:content].first[:tool_use_id]
    assert_equal({ "amount" => 12345, "currency" => "USD" }.to_json, messages[2][:content].first[:content])

    assert_equal({ role: "user", content: "anything else?" }, messages[3])
  end

  test "the chat's summary opens the conversation as a user turn" do
    summary = Assistant::HistoryCompactor.summary_message("Owe Ana $1,250 on the car loan.")
    history = [ summary, { role: "assistant", content: "Anything else?" }, { role: "user", content: "Her rate?" } ]

    messages = Provider::Anthropic::MessageFormatter.new(prompt: "Her rate?", messages: history).build

    assert_equal({ role: "user", content: summary[:content] }, messages[0])
    assert_equal %w[user assistant user], messages.map { |m| m[:role] }
  end

  test "with no summary, turns before the oldest user turn kept are left out" do
    history = [
      tool_call_message("", [ [ "toolu_1", "get_loans", {} ] ]),
      { role: "tool", tool_call_id: "toolu_1", content: "[]" },
      { role: "assistant", content: "No loans." },
      { role: "user", content: "Thanks" }
    ]

    messages = Provider::Anthropic::MessageFormatter.new(prompt: "Thanks", messages: history).build

    assert_equal [ { role: "user", content: "Thanks" } ], messages
  end

  test "renders in-flight function_results as assistant tool_use + user tool_result" do
    formatter = Provider::Anthropic::MessageFormatter.new(
      prompt: "what is my net worth?",
      function_results: [ {
        call_id: "toolu_42",
        name: "get_net_worth",
        arguments: { "currency" => "USD" }.to_json,
        output: { amount: 99, currency: "USD" }
      } ]
    )

    messages = formatter.build

    assert_equal({ role: "user", content: "what is my net worth?" }, messages[0])
    assert_equal "assistant", messages[1][:role]
    assert_equal "tool_use", messages[1][:content].first[:type]
    assert_equal "toolu_42", messages[1][:content].first[:id]
    assert_equal({ "currency" => "USD" }, messages[1][:content].first[:input])

    assert_equal "user", messages[2][:role]
    assert_equal "tool_result", messages[2][:content].first[:type]
    assert_equal "toolu_42", messages[2][:content].first[:tool_use_id]
    assert_includes messages[2][:content].first[:content], "99"
  end

  test "renders each in-flight tool round as its own tool_use + tool_result pair" do
    round_1 = [
      { call_id: "toolu_a", name: "get_accounts", arguments: "{}", output: { "accounts" => [] }, round: 1 }
    ]
    round_2 = [
      { call_id: "toolu_b", name: "get_categories", arguments: "{}", output: { "categories" => [] }, round: 2 },
      { call_id: "toolu_c", name: "get_tags", arguments: "{}", output: { "tags" => [] }, round: 2 }
    ]

    build = ->(function_results) do
      Provider::Anthropic::MessageFormatter.new(prompt: "hi", function_results: function_results).build
    end
    second_request = build.call(round_1)
    third_request = build.call(round_1 + round_2)

    # Each follow-up request must extend the previous one so prompt caching stays valid.
    assert_equal second_request, third_request.first(second_request.size)

    assert_equal %w[user assistant user assistant user], third_request.map { |m| m[:role] }
    assert_equal [ "toolu_a" ], third_request[1][:content].map { |b| b[:id] }
    assert_equal [ "toolu_a" ], third_request[2][:content].map { |b| b[:tool_use_id] }
    assert_equal [ "toolu_b", "toolu_c" ], third_request[3][:content].map { |b| b[:id] }
    assert_equal [ "toolu_b", "toolu_c" ], third_request[4][:content].map { |b| b[:tool_use_id] }
  end

  test "sends each in-flight tool round's turn back as the model returned it, thinking first" do
    turn = [
      { type: "thinking", thinking: "", signature: "sig_1" },
      { type: "tool_use", id: "toolu_a", name: "get_accounts", input: {} }
    ]
    function_results = [
      { call_id: "toolu_a", name: "get_accounts", arguments: "{}", output: [], round: 1, assistant_content: turn },
      { call_id: "toolu_b", name: "get_tags", arguments: "{}", output: [], round: 2 }
    ]

    messages = Provider::Anthropic::MessageFormatter.new(prompt: "hi", function_results: function_results).build

    assert_equal({ role: "assistant", content: turn }, messages[1])
    assert_equal [ "toolu_a" ], messages[2][:content].map { |b| b[:tool_use_id] }
    assert_equal [ { type: "tool_use", id: "toolu_b", name: "get_tags", input: {} } ], messages[3][:content], "a round with no turn in hand is rebuilt"
  end

  # An Anthropic tool_use block returned by the model, persisted as a
  # ToolCall::Function, renders on the next turn with its tool_use_id paired
  # to its result.
  test "ChatParser → ToolCall::Function → MessageFormatter round-trips tool_use_id" do
    anthropic_response = OpenStruct.new(
      id: "msg_abc",
      model: "claude-sonnet-4-6",
      content: [
        OpenStruct.new(type: :tool_use, id: "toolu_round_trip", name: "get_net_worth", input: { "currency" => "USD" })
      ]
    )

    parsed = Provider::Anthropic::ChatParser.new(anthropic_response).parsed
    persisted = ToolCall::Function.from_function_request(parsed.function_requests.first, { "amount" => 12345, "currency" => "USD" })
    result = persisted.to_result
    history = [
      { role: "user", content: "net worth?" },
      { role: "assistant", content: "Your net worth is $12,345.", tool_calls: [ persisted.to_tool_call ] },
      { role: "tool", tool_call_id: result[:call_id], content: result[:output].to_json },
      { role: "user", content: "follow-up" }
    ]

    rebuilt = Provider::Anthropic::MessageFormatter.new(prompt: "follow-up", messages: history).build

    tool_use_block = rebuilt[1][:content].find { |b| b[:type] == "tool_use" }
    tool_result_block = rebuilt[2][:content].first

    assert_equal "toolu_round_trip", tool_use_block[:id]
    assert_equal "toolu_round_trip", tool_result_block[:tool_use_id]
    assert_equal({ "currency" => "USD" }, tool_use_block[:input])
    assert_equal({ "amount" => 12345, "currency" => "USD" }.to_json, tool_result_block[:content])
  end

  test "renders multi-tool assistant turn with all pairings preserved" do
    history = [
      { role: "user", content: "accounts and holdings?" },
      tool_call_message("Looked up your accounts and holdings.", [ [ "toolu_a", "get_accounts", {} ], [ "toolu_b", "get_holdings", {} ] ]),
      { role: "tool", tool_call_id: "toolu_a", content: [ { "id" => 1, "name" => "Checking" } ].to_json },
      { role: "tool", tool_call_id: "toolu_b", content: [ { "ticker" => "VTI", "qty" => 10 } ].to_json },
      { role: "user", content: "follow-up" }
    ]

    messages = Provider::Anthropic::MessageFormatter.new(prompt: "follow-up", messages: history).build

    tool_uses = messages[1][:content].select { |b| b[:type] == "tool_use" }
    tool_results = messages[2][:content]

    assert_equal [ "toolu_a", "toolu_b" ], tool_uses.map { |b| b[:id] }
    assert_equal [ "toolu_a", "toolu_b" ], tool_results.map { |b| b[:tool_use_id] }
    # Anthropic requires the user turn to follow the assistant turn that used tools
    assert_equal "assistant", messages[1][:role]
    assert_equal "user", messages[2][:role]
  end

  test "parses string arguments and nil outputs gracefully" do
    formatter = Provider::Anthropic::MessageFormatter.new(
      prompt: "go",
      function_results: [ {
        call_id: "toolu_x",
        name: "noop",
        arguments: "",
        output: nil
      } ]
    )

    messages = formatter.build

    assert_equal({}, messages[1][:content].first[:input])
    assert_equal "", messages[2][:content].first[:content]
  end

  # Anthropic's tool_use.input MUST be a JSON object (map). If a stored
  # ToolCall::Function record carries arguments that parse to a scalar or
  # array (corrupt row, legacy data, OpenAI cross-bleed), the formatter
  # must coerce them to `{}` so we don't ship an invalid payload.
  test "coerces non-Hash parsed arguments to empty Hash" do
    [ '"hello"', "123", "true", "[1,2,3]" ].each do |non_object_json|
      formatter = Provider::Anthropic::MessageFormatter.new(
        prompt: "go",
        function_results: [ {
          call_id: "toolu_x",
          name: "noop",
          arguments: non_object_json,
          output: nil
        } ]
      )

      messages = formatter.build

      assert_equal({}, messages[1][:content].first[:input],
        "expected empty Hash for arguments=#{non_object_json.inspect}")
    end
  end

  test "coerces non-Hash non-String arguments to empty Hash" do
    formatter = Provider::Anthropic::MessageFormatter.new(
      prompt: "go",
      function_results: [ {
        call_id: "toolu_x",
        name: "noop",
        arguments: [ 1, 2, 3 ],
        output: nil
      } ]
    )

    messages = formatter.build

    assert_equal({}, messages[1][:content].first[:input])
  end

  test "appends steering text blocks after tool_result blocks inside the round user turn, preserving alternation" do
    round_1 = [
      { call_id: "toolu_a", name: "get_accounts", arguments: "{}", output: { "accounts" => [] }, round: 1, steering_messages: [ "Skip transfers", "Only March" ] }
    ]
    round_2 = [
      { call_id: "toolu_b", name: "get_categories", arguments: "{}", output: { "categories" => [] }, round: 2 }
    ]

    second_request = Provider::Anthropic::MessageFormatter.new(prompt: "Categorize all", function_results: round_1).build
    third_request = Provider::Anthropic::MessageFormatter.new(prompt: "Categorize all", function_results: round_1 + round_2).build

    assert_equal second_request, third_request.first(second_request.size)
    assert_equal %w[user assistant user assistant user], third_request.map { |m| m[:role] }
    assert_equal [
      { type: "tool_result", tool_use_id: "toolu_a", content: { "accounts" => [] }.to_json },
      { type: "text", text: "Skip transfers" },
      { type: "text", text: "Only March" }
    ], third_request[2][:content]
  end

  private
    # An OpenAI-shaped assistant message with tool calls, as Assistant::Responder sends history.
    def tool_call_message(content, calls)
      {
        role: "assistant",
        content: content,
        tool_calls: calls.map { |id, name, args| { id: id, type: "function", function: { name: name, arguments: args.to_json } } }
      }
    end
end
