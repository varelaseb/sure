require "test_helper"

class Assistant::ResponderTest < ActiveSupport::TestCase
  include ProviderTestHelper

  class EchoFunction < Assistant::Function
    def self.name = "echo"
    def self.description = "Echoes the received arguments"
    def call(params = {}) = params
  end

  setup do
    @chat = chats(:two)
    @message = @chat.messages.create!(
      type: "UserMessage",
      content: "What is my net worth?",
      ai_model: "gpt-4.1"
    )
    @llm = mock
    @llm.stubs(:supports_responses_endpoint?).returns(true)
    @responder = Assistant::Responder.new(
      message: @message, model: "gpt-4.1",
      instructions: "instructions",
      function_tool_caller: Assistant::FunctionToolCaller.new([ EchoFunction.new(nil) ]),
      llm: @llm
    )
  end

  test "an actual provider attempt captures daily use even when the provider fails" do
    Usage.expects(:capture).with("ai_assistant_served_daily").once
    @llm.expects(:chat_response).raises(IOError)
    assert_raises(IOError) { @responder.respond }
  end

  test "group_by_round splits consecutive results by round and keeps untagged results together" do
    a = { call_id: "a", round: 1 }
    b = { call_id: "b", round: 2 }
    c = { call_id: "c", round: 2 }

    assert_equal [ [ a ], [ b, c ] ], Assistant::Responder.group_by_round([ a, b, c ])
    assert_equal [ [ { call_id: "x" }, { call_id: "y" } ] ],
                 Assistant::Responder.group_by_round([ { call_id: "x" }, { call_id: "y" } ])
    assert_equal [], Assistant::Responder.group_by_round([])
  end

  test "streamed chunks that are only whitespace are emitted so the spaces before numbers survive" do
    reply = Provider::LlmConcept::ChatResponse.new(
      id: "1", model: "gpt-4.1",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "1", output_text: "as of 10-22-2026") ],
      function_requests: []
    )

    @llm.stubs(:chat_response).with do |_prompt, **kwargs|
      [ "as", " of", " ", "10", "-", "22", "-", "202", "6" ].each do |text|
        kwargs[:streamer].call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: text, usage: nil))
      end
      true
    end.returns(provider_success_response(reply))

    streamed = []
    @responder.on(:output_text) { |text| streamed << text }
    @responder.respond

    assert_equal "as of 10-22-2026", streamed.join
  end

  test "leading whitespace-only chunks are held back and emitted with the first non-blank chunk" do
    reply = Provider::LlmConcept::ChatResponse.new(
      id: "1", model: "gpt-4.1",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "1", output_text: "\n Hello there") ],
      function_requests: []
    )

    @llm.stubs(:chat_response).with do |_prompt, **kwargs|
      [ "\n", " ", "Hello", " ", "there" ].each do |text|
        kwargs[:streamer].call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: text, usage: nil))
      end
      true
    end.returns(provider_success_response(reply))

    streamed = []
    @responder.on(:output_text) { |text| streamed << text }
    @responder.respond

    assert_equal "\n Hello", streamed.first
    assert_equal "\n Hello there", streamed.join
  end

  test "text a later round streams starts a new paragraph after an earlier round's text" do
    function_request = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "1", call_id: "1", function_name: "echo", function_args: "{}"
    )
    tool_response = Provider::LlmConcept::ChatResponse.new(
      id: "1", model: "gpt-4.1",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "1", output_text: "I'm undoing it now.") ],
      function_requests: [ function_request ]
    )
    text_response = Provider::LlmConcept::ChatResponse.new(
      id: "2", model: "gpt-4.1",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "2", output_text: "I've pointed it back.") ],
      function_requests: []
    )
    rounds = [ [ "I'm undoing", " it now." ], [ " ", "I've pointed", " it back." ] ]

    @llm.stubs(:chat_response).with do |_prompt, **kwargs|
      rounds.shift.each do |text|
        kwargs[:streamer].call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: text, usage: nil))
      end
      true
    end.returns(provider_success_response(tool_response), provider_success_response(text_response))

    streamed = []
    @responder.on(:output_text) { |text| streamed << text }
    @responder.respond

    assert_equal "I'm undoing it now.\n\nI've pointed it back.", streamed.join
  end

  test "final round requests forbid tool calls via tool_choice while keeping tool definitions" do
    function_request = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "1", call_id: "1", function_name: "echo", function_args: "{}"
    )
    tool_response = Provider::LlmConcept::ChatResponse.new(
      id: "1", model: "gpt-4.1", messages: [], function_requests: [ function_request ]
    )
    text_response = Provider::LlmConcept::ChatResponse.new(
      id: "2", model: "gpt-4.1",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "2", output_text: "Here is what I found") ],
      function_requests: []
    )

    functions_seen = []
    tool_choices_seen = []

    @llm.stubs(:chat_response).with do |_prompt, **kwargs|
      functions_seen << kwargs[:functions]
      tool_choices_seen << kwargs[:tool_choice]
      true
    end.returns(
      provider_success_response(tool_response),
      provider_success_response(tool_response),
      provider_success_response(text_response)
    )

    with_iteration_cap(2) do
      @responder.respond
    end

    # Every request carries the real tool definitions — Anthropic rejects
    # messages containing tool blocks when no tools are defined — and only the
    # request after the final permitted round forbids further calls.
    assert_operator functions_seen.size, :>=, 2
    assert functions_seen.last.present?
    assert_equal functions_seen.first, functions_seen.last
    assert_equal :none, tool_choices_seen.last
    assert tool_choices_seen[0..-2].all?(&:nil?)
  end

  test "every request of an answer, each tool round included, asks for the instance's effort, or for none when unset" do
    function_request = Provider::LlmConcept::ChatFunctionRequest.new(id: "1", call_id: "1", function_name: "echo", function_args: "{}")
    tool_response = Provider::LlmConcept::ChatResponse.new(id: "1", model: "gpt-4.1", messages: [], function_requests: [ function_request ])
    text_response = Provider::LlmConcept::ChatResponse.new(
      id: "2", model: "gpt-4.1", messages: [ Provider::LlmConcept::ChatMessage.new(id: "2", output_text: "Done") ], function_requests: []
    )
    Setting.stubs(:llm_reasoning_effort).returns(nil)

    { "medium" => "medium", nil => nil }.each do |set, expected|
      efforts = []
      llm = mock
      llm.stubs(:supports_responses_endpoint?).returns(true)
      llm.stubs(:chat_response).with { |_prompt, **kwargs| efforts << kwargs.fetch(:reasoning_effort, :missing) }
         .returns(provider_success_response(tool_response), provider_success_response(text_response))
      responder = Assistant::Responder.new(
        message: @message, model: "gpt-4.1", instructions: "instructions",
        function_tool_caller: Assistant::FunctionToolCaller.new([ EchoFunction.new(nil) ]), llm:
      )

      with_env_overrides("LLM_REASONING_EFFORT" => set) { responder.respond }

      assert_operator efforts.size, :>=, 2, "a tool round and the answer"
      assert_equal [ expected ], efforts.uniq
    end
  end

  test "omits reasoning_effort when the model identifier already encodes an effort suffix" do
    function_request = Provider::LlmConcept::ChatFunctionRequest.new(id: "1", call_id: "1", function_name: "echo", function_args: "{}")
    tool_response = Provider::LlmConcept::ChatResponse.new(id: "1", model: "gemini-4-neon-medium", messages: [], function_requests: [ function_request ])
    text_response = Provider::LlmConcept::ChatResponse.new(
      id: "2", model: "gemini-4-neon-medium", messages: [ Provider::LlmConcept::ChatMessage.new(id: "2", output_text: "Done") ], function_requests: []
    )

    %w[gemini-4-neon-low gemini-4-carbon-medium claude-opus-5-5-high gemini-4-hydrogen-xhigh].each do |suffixed_model|
      efforts = []
      llm = mock
      llm.stubs(:supports_responses_endpoint?).returns(true)
      llm.stubs(:chat_response).with { |_prompt, **kwargs| efforts << kwargs.fetch(:reasoning_effort, :missing) }
         .returns(provider_success_response(tool_response), provider_success_response(text_response))
      responder = Assistant::Responder.new(
        message: @message, model: suffixed_model, instructions: "instructions",
        function_tool_caller: Assistant::FunctionToolCaller.new([ EchoFunction.new(nil) ]), llm: llm
      )

      with_env_overrides("LLM_REASONING_EFFORT" => "high") { responder.respond }

      assert_equal [ nil ], efforts.uniq, "expected no conflicting effort for #{suffixed_model}"
    end
  end

  test "each in-flight tool result carries the turn that asked for it, for a provider that sends it back" do
    turn = [ { type: "thinking", thinking: "", signature: "sig" }, { type: "tool_use", id: "1", name: "echo", input: {} } ]
    function_request = Provider::LlmConcept::ChatFunctionRequest.new(id: "1", call_id: "1", function_name: "echo", function_args: "{}")
    tool_response = Provider::LlmConcept::ChatResponse.new(id: "1", model: "claude-sonnet-4-6", messages: [], function_requests: [ function_request ], assistant_content: turn)
    text_response = Provider::LlmConcept::ChatResponse.new(
      id: "2", model: "claude-sonnet-4-6", messages: [ Provider::LlmConcept::ChatMessage.new(id: "2", output_text: "Done") ], function_requests: []
    )
    sent = []
    llm = mock
    llm.stubs(:supports_responses_endpoint?).returns(false)
    llm.stubs(:chat_response).with { |_prompt, **kwargs| sent << kwargs[:function_results] }
       .returns(provider_success_response(tool_response), provider_success_response(text_response))
    responder = Assistant::Responder.new(
      message: @message, model: "gpt-4.1", instructions: "instructions",
      function_tool_caller: Assistant::FunctionToolCaller.new([ EchoFunction.new(nil) ]), llm:
    )

    responder.respond

    assert_equal [ [ 1, turn ] ], sent.last.map { |result| [ result[:round], result[:assistant_content] ] }
  end

  test "a model that keeps calling tools past the final round ends with a worded answer, not an error" do
    function_request = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "1", call_id: "1", function_name: "echo", function_args: "{}"
    )
    tool_response = Provider::LlmConcept::ChatResponse.new(
      id: "1", model: "gpt-4.1", messages: [], function_requests: [ function_request ]
    )

    @llm.stubs(:chat_response).returns(provider_success_response(tool_response))
    streamed = []
    @responder.on(:output_text) { |text| streamed << text }

    with_iteration_cap(2) { @responder.respond }

    assert_equal [ I18n.t("assistant.responder.round_limit") ], streamed
  end

  test "each request after a tool round tells the model its rounds left, and the last tells it to answer" do
    function_request = Provider::LlmConcept::ChatFunctionRequest.new(id: "1", call_id: "1", function_name: "echo", function_args: "{}")
    tool_response = Provider::LlmConcept::ChatResponse.new(id: "1", model: "gpt-4.1", messages: [], function_requests: [ function_request ])
    text_response = Provider::LlmConcept::ChatResponse.new(
      id: "2", model: "gpt-4.1", messages: [ Provider::LlmConcept::ChatMessage.new(id: "2", output_text: "Done") ], function_requests: []
    )
    notes = []
    @llm.stubs(:chat_response).with { |_prompt, **kwargs| notes << kwargs[:function_results].last&.dig(:output) }
        .returns(provider_success_response(tool_response), provider_success_response(tool_response), provider_success_response(text_response))

    with_iteration_cap(2) { @responder.respond }

    assert_nil notes.first
    assert_equal 1, notes.second[:tool_rounds_left]
    assert_nil notes.second[:note]
    assert_equal 0, notes.third[:tool_rounds_left]
    assert_match(/say what you did not get to/, notes.third[:note])
  end

  test "a tool result that is not an object keeps its value beside the rounds left" do
    function_request = Provider::LlmConcept::ChatFunctionRequest.new(id: "1", call_id: "1", function_name: "echo", function_args: "{}")
    tool_response = Provider::LlmConcept::ChatResponse.new(id: "1", model: "gpt-4.1", messages: [], function_requests: [ function_request ])
    text_response = Provider::LlmConcept::ChatResponse.new(
      id: "2", model: "gpt-4.1", messages: [ Provider::LlmConcept::ChatMessage.new(id: "2", output_text: "Done") ], function_requests: []
    )
    EchoFunction.any_instance.stubs(:call).returns("plain text")
    outputs = []
    @llm.stubs(:chat_response).with { |_prompt, **kwargs| outputs << kwargs[:function_results].last&.dig(:output) }
        .returns(provider_success_response(tool_response), provider_success_response(text_response))

    with_iteration_cap(3) { @responder.respond }

    assert_equal({ result: "plain text", tool_rounds_left: 2 }, outputs.last)
  end

  test "the round limit is 40 unless the instance sets another" do
    with_iteration_cap(nil) { assert_equal 40, Assistant::Responder.max_tool_call_iterations }
    with_iteration_cap(1) { assert_equal 1, Assistant::Responder.max_tool_call_iterations }
  end

  test "every chat request asks for thinking summaries, while history compaction does not" do
    function_request = Provider::LlmConcept::ChatFunctionRequest.new(id: "1", call_id: "1", function_name: "echo", function_args: "{}")
    tool_response = Provider::LlmConcept::ChatResponse.new(id: "1", model: "gpt-4.1", messages: [], function_requests: [ function_request ])
    text_response = Provider::LlmConcept::ChatResponse.new(
      id: "2", model: "gpt-4.1", messages: [ Provider::LlmConcept::ChatMessage.new(id: "2", output_text: "Done") ], function_requests: []
    )
    summary_response = Provider::LlmConcept::ChatResponse.new(
      id: "s", model: "gpt-4.1", messages: [ Provider::LlmConcept::ChatMessage.new(id: "s", output_text: "Summary") ], function_requests: []
    )

    @message.destroy!
    12.times { |i| @chat.messages.create!(type: "UserMessage", content: "Filler turn #{i} about groceries and budgets.", ai_model: "gpt-4.1", created_at: (100 - i).seconds.ago) }
    message = @chat.messages.create!(type: "UserMessage", content: "Latest question", ai_model: "gpt-4.1")

    seen = []
    llm = mock
    llm.stubs(:supports_responses_endpoint?).returns(false)
    llm.stubs(:max_history_tokens).returns(250)
    llm.stubs(:chat_response).with do |_prompt, **kwargs|
      seen << { functions: kwargs[:functions].present?, thinking_summary: kwargs.fetch(:thinking_summary, :omitted) }
      true
    end.returns(
      provider_success_response(summary_response),
      provider_success_response(tool_response),
      provider_success_response(text_response)
    )

    responder = Assistant::Responder.new(
      message: message, model: "gpt-4.1", instructions: "instructions",
      function_tool_caller: Assistant::FunctionToolCaller.new([ EchoFunction.new(nil) ]), llm: llm
    )
    responder.respond

    assert_equal [
      { functions: false, thinking_summary: :omitted },
      { functions: true, thinking_summary: true },
      { functions: true, thinking_summary: true }
    ], seen
  end

  test "history compaction emits request and Thinking progress when taking its place" do
    summary_response = Provider::LlmConcept::ChatResponse.new(
      id: "s", model: "gpt-4.1", messages: [ Provider::LlmConcept::ChatMessage.new(id: "s", output_text: "Summary") ], function_requests: []
    )
    text_response = Provider::LlmConcept::ChatResponse.new(
      id: "1", model: "gpt-4.1", messages: [ Provider::LlmConcept::ChatMessage.new(id: "1", output_text: "Done") ], function_requests: []
    )

    @message.destroy!
    12.times { |i| @chat.messages.create!(type: "UserMessage", content: "Filler turn #{i} about groceries and budgets.", ai_model: "gpt-4.1", created_at: (100 - i).seconds.ago) }
    message = @chat.messages.create!(type: "UserMessage", content: "Latest question", ai_model: "gpt-4.1")

    llm = mock
    llm.stubs(:supports_responses_endpoint?).returns(false)
    llm.stubs(:max_history_tokens).returns(250)
    llm.stubs(:chat_response).returns(
      provider_success_response(summary_response),
      provider_success_response(text_response)
    )

    responder = Assistant::Responder.new(
      message: message, model: "gpt-4.1", instructions: "instructions",
      function_tool_caller: Assistant::FunctionToolCaller.new([ EchoFunction.new(nil) ]), llm: llm
    )

    events = []
    responder.on(:request) { |waited| events << [ :request, waited ] }
    responder.on(:progress) { |label| events << [ :progress, label ] }
    responder.respond

    assert_equal [
      [ :request, 0 ],
      [ :progress, I18n.t("chats.thinking") ],
      [ :request, 0 ],
      [ :progress, I18n.t("chats.thinking") ]
    ], events
  end

  test "emits progress across thinking summaries, tool steps, multi-round thinking, and writing without leaking summaries into output_text" do
    labeled_fn = Class.new(Assistant::Function) do
      def self.name = "create_rule"
      def self.description = "Creates a rule"
      def progress_label(params = {}) = "Creating a rule for #{params['merchant']}"
      def call(params = {}) = { ok: true, merchant: params["merchant"] }
    end

    function_request = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "1", call_id: "1", function_name: "create_rule", function_args: { merchant: "Rappi" }.to_json
    )
    round1_response = Provider::LlmConcept::ChatResponse.new(
      id: "1", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "1", output_text: "Previews look clean.") ],
      function_requests: [ function_request ]
    )
    round2_response = Provider::LlmConcept::ChatResponse.new(
      id: "2", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "2", output_text: "All done.") ],
      function_requests: []
    )

    round = 0
    @llm.stubs(:chat_response).with do |_prompt, **kwargs|
      round += 1
      streamer = kwargs[:streamer]
      if round == 1
        streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary_part", data: nil, usage: nil))
        streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary", data: "### **Checking** which merchants already have rules\n", usage: nil))
        streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary_part", data: nil, usage: nil))
        streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary", data: "- Planning rule for `Rappi`", usage: nil))
        streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: "Previews look clean.", usage: nil))
      else
        streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary_part", data: nil, usage: nil))
        streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary", data: "**Confirming** all transactions updated\n", usage: nil))
        streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: "All done.", usage: nil))
      end
      true
    end.returns(provider_success_response(round1_response), provider_success_response(round2_response))

    responder = Assistant::Responder.new(
      message: @message, model: "claude-sonnet-4-6", instructions: "instructions",
      function_tool_caller: Assistant::FunctionToolCaller.new([ labeled_fn.new(nil) ]), llm: @llm
    )

    progress_events = []
    text_events = []
    responder.on(:progress) { |label| progress_events << label }
    responder.on(:output_text) { |text| text_events << text }
    responder.respond

    assert_equal [
      I18n.t("chats.thinking"),
      "Checking which merchants already have rules",
      "Planning rule for Rappi",
      I18n.t("chats.writing"),
      "Creating a rule for Rappi",
      I18n.t("chats.thinking"),
      "Confirming all transactions updated",
      I18n.t("chats.writing")
    ], progress_events

    assert_equal "Previews look clean.\n\nAll done.", text_events.join
    assert_not_includes text_events.join, "Checking which merchants"
    assert_not_includes text_events.join, "Confirming all transactions"
  end

  test "thinking summary tracker throttles rapid token deltas while updating on completed lines and elapsed intervals" do
    now = 0.0
    tracker = Assistant::Responder::ThinkingSummaryTracker.new(throttle_seconds: 0.5, clock: -> { now })

    assert_nil tracker.push("**")
    assert_nil tracker.push("Checking")

    now = 0.05
    assert_equal "Checking upcoming", tracker.push(" upcoming")

    # Within throttle window on the same line: suppressed
    now = 0.10
    assert_nil tracker.push(" bills")

    # Completing the line with a newline flushes the full cleaned heading
    now = 0.12
    assert_equal "Checking upcoming bills", tracker.push("**\n\n")

    # Single-word start of next paragraph does not overwrite the heading
    now = 0.15
    assert_nil tracker.push("I")

    # After throttle interval, live text updates
    now = 0.70
    assert_equal "I will compare due dates", tracker.push(" will compare due dates")

    # New summary part resets buffer and throttle immediately
    tracker.reset_part!
    now = 0.71
    assert_equal "Comparing interest rates", tracker.push("**Comparing interest rates**")
  end

  test "empty or formatting-only thinking summary chunks leave progress on Thinking" do
    reply = Provider::LlmConcept::ChatResponse.new(
      id: "1", model: "gpt-4.1",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "1", output_text: "Hello") ],
      function_requests: []
    )

    @llm.stubs(:chat_response).with do |_prompt, **kwargs|
      streamer = kwargs[:streamer]
      streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary_part", data: nil, usage: nil))
      streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "thinking_summary", data: "   \n***\n---", usage: nil))
      streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: "Hello", usage: nil))
      true
    end.returns(provider_success_response(reply))

    progress_events = []
    @responder.on(:progress) { |label| progress_events << label }
    @responder.respond

    assert_equal [ I18n.t("chats.thinking"), I18n.t("chats.writing") ], progress_events
  end

  test "split steering round resets follows_text so continuation bubble does not start with paragraph break" do
    function_request = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "1", call_id: "1", function_name: "echo", function_args: "{}"
    )
    tool_response = Provider::LlmConcept::ChatResponse.new(
      id: "1", model: "gpt-4.1",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "1", output_text: "Part one.") ],
      function_requests: [ function_request ]
    )
    text_response = Provider::LlmConcept::ChatResponse.new(
      id: "2", model: "gpt-4.1",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "2", output_text: "Part two.") ],
      function_requests: []
    )
    rounds = [ [ "Part one." ], [ "Part two." ] ]
    @llm.stubs(:chat_response).with do |_prompt, **kwargs|
      rounds.shift.each do |text|
        kwargs[:streamer].call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: text, usage: nil))
      end
      true
    end.returns(provider_success_response(tool_response), provider_success_response(text_response))

    call_count = 0
    take_steering = ->(finish_if_empty: false) do
      call_count += 1
      if call_count == 2
        Chat::SteerIntake.new(taken_messages: [ "Only March" ], assistant_message: nil, split: true, finished: false)
      else
        Chat::SteerIntake.new(taken_messages: [], assistant_message: nil, split: false, finished: finish_if_empty)
      end
    end

    responder = Assistant::Responder.new(
      message: @message, model: "gpt-4.1", instructions: "instructions",
      function_tool_caller: Assistant::FunctionToolCaller.new([ EchoFunction.new(nil) ]),
      llm: @llm,
      take_steering_messages: take_steering
    )

    streamed = []
    responder.on(:output_text) { |text| streamed << text }
    assert responder.respond

    assert_equal [ "Part one.", "Part two." ], streamed
  end

  test "tool calls after a steer receive the steering UserMessage so ChangeLog records its ID" do
    rename_fn = Class.new(Assistant::Function) do
      def self.name = "rename_tag"
      def self.description = "Renames a tag"
      def call(params = {})
        tag = family.tags.find(params["id"])
        tag.update!(name: params["name"])
        { ok: true }
      end
    end

    tag = @chat.user.family.tags.create!(name: "Initial Tag")
    steer_message = @chat.messages.create!(
      type: "UserMessage",
      content: "Actually rename it to Steered Tag",
      ai_model: "gpt-4.1",
      skip_auto_ask: true
    )

    first_answer = Provider::LlmConcept::ChatResponse.new(
      id: "resp_1", model: "gpt-4.1",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "No changes made yet.") ],
      function_requests: []
    )
    tool_request = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "call_1", call_id: "call_1",
      function_name: "rename_tag",
      function_args: { id: tag.id, name: "Steered Tag" }.to_json
    )
    tool_response = Provider::LlmConcept::ChatResponse.new(
      id: "resp_2", model: "gpt-4.1",
      messages: [],
      function_requests: [ tool_request ]
    )
    final_answer = Provider::LlmConcept::ChatResponse.new(
      id: "resp_3", model: "gpt-4.1",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m3", output_text: "Renamed the tag.") ],
      function_requests: []
    )

    @llm.stubs(:chat_response).returns(
      provider_success_response(first_answer),
      provider_success_response(tool_response),
      provider_success_response(final_answer)
    )

    intake_call = 0
    take_steering = ->(finish_if_empty: false) do
      intake_call += 1
      if intake_call == 2 && finish_if_empty
        Chat::SteerIntake.new(taken_messages: [ steer_message ], assistant_message: nil, split: true, finished: false)
      else
        Chat::SteerIntake.new(taken_messages: [], assistant_message: nil, split: false, finished: finish_if_empty)
      end
    end

    responder = Assistant::Responder.new(
      message: @message,
      model: "gpt-4.1",
      instructions: "instructions",
      function_tool_caller: Assistant::FunctionToolCaller.new([ rename_fn.new(@chat.user) ]),
      llm: @llm,
      take_steering_messages: take_steering
    )

    io = StringIO.new
    original_logger = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(io)
    begin
      assert responder.respond
    ensure
      Rails.logger = original_logger
    end

    logged = io.string.lines.filter_map do |line|
      JSON.parse(line.split(Assistant::ChangeLog::LOG_TAG, 2).last) if line.include?(Assistant::ChangeLog::LOG_TAG)
    end
    assert_equal 1, logged.size
    assert_equal steer_message.id, logged.first["message_id"]
    assert_equal @chat.id, logged.first["chat_id"]
    assert_equal "Steered Tag", tag.reload.name
  end

  private
    def with_iteration_cap(value)
      previous = ENV["ASSISTANT_MAX_TOOL_CALL_ITERATIONS"]
      ENV["ASSISTANT_MAX_TOOL_CALL_ITERATIONS"] = value&.to_s
      yield
    ensure
      ENV["ASSISTANT_MAX_TOOL_CALL_ITERATIONS"] = previous
    end
end
