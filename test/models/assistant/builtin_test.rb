require "test_helper"

class Assistant::BuiltinTest < ActiveSupport::TestCase
  include ProviderTestHelper
  include ActiveJob::TestHelper

  class MerchantRuleTool < Assistant::Function
    def self.name = "create_rule"
    def self.description = "Creates a rule for a merchant"
    def progress_label(params = {}) = "Creating a rule for #{params['merchant']}"
    def call(params = {}) = { created: true, merchant: params["merchant"] }
  end

  setup do
    @chat = chats(:two)
    @chat.messages.destroy_all
    @user_message = @chat.messages.create!(
      type: "UserMessage",
      content: "Make a rule for Rappi",
      ai_model: "claude-sonnet-4-6",
      skip_auto_ask: true
    )
    @pending = AssistantMessage.create!(
      chat: @chat,
      content: "",
      ai_model: "claude-sonnet-4-6",
      status: :pending
    )
    @provider = mock
    @provider.stubs(:supports_responses_endpoint?).returns(true)
    Chat.stubs(:default_model).returns("claude-sonnet-4-6")
    @assistant = Assistant::Builtin.new(@chat, instructions: "test", functions: [ MerchantRuleTool ])
    @assistant.stubs(:get_model_provider).with("claude-sonnet-4-6").returns(@provider)
  end

  test "streams multi-round progress while keeping message pending until finish! clears status" do
    tool_req = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "call_1", call_id: "call_1", function_name: "create_rule", function_args: { merchant: "Rappi" }.to_json
    )
    round1 = Provider::LlmConcept::ChatResponse.new(
      id: "resp_1", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "Previews look clean.") ],
      function_requests: [ tool_req ]
    )
    round2 = Provider::LlmConcept::ChatResponse.new(
      id: "resp_2", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m2", output_text: "Rule created.") ],
      function_requests: []
    )

    observed_states = []
    round = 0
    @provider.stubs(:chat_response).with do |_prompt, **kwargs|
      round += 1
      streamer = kwargs[:streamer]
      if round == 1
        observed_states << snapshot(@pending)
        streamer.call(chunk("thinking_summary_part", nil))
        streamer.call(chunk("thinking_summary", "**Checking which merchants already have rules**\n"))
        observed_states << snapshot(@pending)
        streamer.call(chunk("output_text", "Previews look clean."))
        observed_states << snapshot(@pending)
      else
        observed_states << snapshot(@pending)
        streamer.call(chunk("output_text", "Rule created."))
        observed_states << snapshot(@pending)
      end
      true
    end.returns(provider_success_response(round1), provider_success_response(round2))

    # Capture state during tool execution too (between round 1 and round 2)
    tool_state = nil
    MerchantRuleTool.any_instance.stubs(:call).with do |_params|
      tool_state = snapshot(@pending)
      true
    end.returns({ created: true })

    streams = capture_turbo_stream_broadcasts(@chat) do
      @assistant.respond_to(@user_message, assistant_message: @pending)
    end

    assert_equal [
      { status: "pending", progress: I18n.t("chats.thinking"), content: "" },
      { status: "pending", progress: "Checking which merchants already have rules", content: "" },
      { status: "pending", progress: I18n.t("chats.writing"), content: "Previews look clean." },
      { status: "pending", progress: I18n.t("chats.thinking"), content: "Previews look clean." },
      { status: "pending", progress: I18n.t("chats.writing"), content: "Previews look clean.\n\nRule created." }
    ], observed_states
    assert_equal({ status: "pending", progress: "Creating a rule for Rappi", content: "Previews look clean." }, tool_state)

    @pending.reload
    assert @pending.complete?
    assert_nil @pending.progress
    assert_equal "Previews look clean.\n\nRule created.", @pending.content
    assert_not_includes @pending.content, "Checking which merchants"
    assert_nil @chat.reload.error

    final_stream = streams.last
    assert_equal "update", final_stream["action"]
    assert_equal "assistant_message_#{@pending.id}", final_stream["target"]
    assert_not_includes final_stream.to_html, "data-testid=\"assistant-status\""
  end

  test "round limit finishes message and clears status line without error" do
    tool_req = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "call_1", call_id: "call_1", function_name: "create_rule", function_args: { merchant: "Rappi" }.to_json
    )
    tool_resp = Provider::LlmConcept::ChatResponse.new(
      id: "resp_1", model: "claude-sonnet-4-6", messages: [], function_requests: [ tool_req ]
    )
    @provider.stubs(:chat_response).returns(provider_success_response(tool_resp))

    with_env_overrides("ASSISTANT_MAX_TOOL_CALL_ITERATIONS" => "1") do
      @assistant.respond_to(@user_message, assistant_message: @pending)
    end

    @pending.reload
    assert @pending.complete?
    assert_nil @pending.progress
    assert_equal I18n.t("assistant.responder.round_limit"), @pending.content
    assert_nil @chat.reload.error
  end

  test "error after partial text marks message failed, clears progress, broadcasts removal of status, and records chat error" do
    boom = StandardError.new("stream interrupted")
    @provider.stubs(:chat_response).with do |_prompt, **kwargs|
      kwargs[:streamer].call(chunk("output_text", "Partial reply"))
      true
    end.returns(provider_error_response(boom))

    streams = capture_turbo_stream_broadcasts(@chat) do
      @assistant.respond_to(@user_message, assistant_message: @pending)
    end

    @pending.reload
    assert @pending.failed?
    assert_nil @pending.progress
    assert_equal "Partial reply", @pending.content
    assert @chat.reload.error.present?

    message_updates = streams.select { |s| s["action"] == "update" && s["target"] == "assistant_message_#{@pending.id}" }
    assert_not_empty message_updates
    assert_not_includes message_updates.last.to_html, "data-testid=\"assistant-status\""
  end

  test "error before any text destroys the pending bubble and records chat error" do
    boom = StandardError.new("provider error")
    @provider.stubs(:chat_response).returns(provider_error_response(boom))

    @assistant.respond_to(@user_message, assistant_message: @pending)

    assert_not AssistantMessage.exists?(@pending.id)
    assert @chat.reload.error.present?
  end

  test "does not resurrect a pending bubble the watchdog already destroyed mid-reply" do
    job_copy = AssistantMessage.find(@pending.id)
    reply = Provider::LlmConcept::ChatResponse.new(
      id: "resp_1", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "Late answer") ],
      function_requests: []
    )
    @provider.stubs(:chat_response).with do |_prompt, **kwargs|
      @pending.destroy!
      kwargs[:streamer].call(chunk("thinking_summary", "**Still thinking about your accounts**\n"))
      kwargs[:streamer].call(chunk("output_text", "Late answer"))
      true
    end.returns(provider_success_response(reply))

    @assistant.respond_to(@user_message, assistant_message: job_copy)

    assert_not AssistantMessage.exists?(job_copy.id)
  end

  test "reports Thinking once per request through :progress while recording gate wait through :request" do
    reply = Provider::LlmConcept::ChatResponse.new(
      id: "resp_1", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "Done.") ],
      function_requests: []
    )
    Ai::Sequencer.stubs(:hold_for_chat).with do |_endpoint, on_place:, **_kwargs|
      on_place.call(4.5)
      true
    end.yields.returns(provider_success_response(reply))
    @provider.stubs(:chat_response).returns(provider_success_response(reply))

    @pending.expects(:waited!).with(4.5).once
    @pending.expects(:report_progress!).with(I18n.t("chats.thinking")).once

    @assistant.respond_to(@user_message, assistant_message: @pending)
  end

  test "responds using the chat's pinned ai_model when supported and updates assistant_message" do
    @chat.update!(ai_model: "gemini-4-carbon-medium")
    @assistant.stubs(:get_model_provider).with("gemini-4-carbon-medium").returns(@provider)

    reply = Provider::LlmConcept::ChatResponse.new(
      id: "resp_pinned", model: "gemini-4-carbon-medium",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "Answered with Carbon.") ],
      function_requests: []
    )

    seen_model = nil
    @provider.expects(:chat_response).with do |_prompt, **kwargs|
      seen_model = kwargs[:model]
      kwargs[:streamer].call(chunk("output_text", "Answered with Carbon."))
      true
    end.returns(provider_success_response(reply))

    @assistant.respond_to(@user_message, assistant_message: @pending)

    assert_equal "gemini-4-carbon-medium", seen_model
    assert_equal "gemini-4-carbon-medium", @pending.reload.ai_model
    assert @pending.complete?
  end

  test "falls back to Chat.default_model when the chat's pinned ai_model is no longer supported" do
    @chat.update!(ai_model: "retired-model-high")
    @assistant.stubs(:get_model_provider).with("retired-model-high").returns(nil)

    reply = Provider::LlmConcept::ChatResponse.new(
      id: "resp_fallback", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "Answered with default.") ],
      function_requests: []
    )

    seen_model = nil
    @provider.expects(:chat_response).with do |_prompt, **kwargs|
      seen_model = kwargs[:model]
      kwargs[:streamer].call(chunk("output_text", "Answered with default."))
      true
    end.returns(provider_success_response(reply))

    @assistant.respond_to(@user_message, assistant_message: @pending)

    assert_equal "claude-sonnet-4-6", seen_model
    assert_equal "claude-sonnet-4-6", @pending.reload.ai_model
    assert @pending.complete?
  end

  test "resolve_model_and_provider falls back to Chat.default_model for a retired custom gateway model" do
    Chat.unstub(:default_model)
    @chat.update!(ai_model: "model-no-longer-offered")

    stub_request(:get, "https://gateway.example.test/v1/models")
      .to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          data: [
            { id: "gemini-4-neon-high", owned_by: "antigravity" },
            { id: "gemini-4-carbon-medium", owned_by: "antigravity" }
          ]
        }.to_json
      )

    with_env_overrides(
      OPENAI_ACCESS_TOKEN: "gw-secret",
      OPENAI_URI_BASE: "https://gateway.example.test/v1",
      OPENAI_MODEL: "gemini-4-neon-high",
      ANTHROPIC_ACCESS_TOKEN: nil,
      ANTHROPIC_API_KEY: nil
    ) do
      builtin = Assistant::Builtin.new(@chat, instructions: "test", functions: [])
      model, provider = builtin.send(:resolve_model_and_provider)

      assert_equal "gemini-4-neon-high", model
      assert_instance_of Provider::Openai, provider
    end
  end

  test "steers before the first model request without leaving an empty assistant bubble above the steer" do
    @pending.started!
    steer = @chat.post_user_message(content: "Only March please", ai_model: "claude-sonnet-4-6")

    reply = Provider::LlmConcept::ChatResponse.new(
      id: "resp_1", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "Done for March.") ],
      function_requests: []
    )
    seen_calls = []
    @provider.stubs(:chat_response).with do |prompt, **kwargs|
      seen_calls << { prompt: prompt, steering_messages: kwargs[:steering_messages] }
      kwargs[:streamer].call(chunk("output_text", "Done for March."))
      true
    end.returns(provider_success_response(reply))

    @assistant.respond_to(@user_message, assistant_message: @pending)

    assert_equal [ { prompt: "Make a rule for Rappi", steering_messages: [ "Only March please" ] } ], seen_calls
    assert steer.reload.complete?
    assert @pending.reload.complete?
    assert_equal "Done for March.", @pending.content
    assert_empty @chat.queued_steering_messages

    ordered = @chat.thread_messages.to_a
    assert_equal [ @user_message.id, steer.id, @pending.id ], ordered.last(3).map(&:id)
  end

  test "steers between tool rounds after words were streamed, preserving pre-steer words above and continuation below" do
    @pending.started!
    tool_req = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "call_1", call_id: "call_1", function_name: "create_rule", function_args: { merchant: "Rappi" }.to_json
    )
    round1 = Provider::LlmConcept::ChatResponse.new(
      id: "resp_1", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "Found 411 uncategorized transactions.") ],
      function_requests: [ tool_req ]
    )
    round2 = Provider::LlmConcept::ChatResponse.new(
      id: "resp_2", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m2", output_text: "Skipped transfers and categorized March.") ],
      function_requests: []
    )

    steer = nil
    MerchantRuleTool.any_instance.stubs(:call).with do |_params|
      steer = @chat.post_user_message(content: "Skip transfers and only do March", ai_model: "claude-sonnet-4-6")
      true
    end.returns({ created: true })

    round = 0
    seen_calls = []
    @provider.stubs(:chat_response).with do |prompt, **kwargs|
      round += 1
      seen_calls << {
        prompt: prompt,
        previous_response_id: kwargs[:previous_response_id],
        function_results: kwargs[:function_results]
      }
      if round == 1
        kwargs[:streamer].call(chunk("output_text", "Found 411 uncategorized transactions."))
      else
        kwargs[:streamer].call(chunk("output_text", "Skipped transfers and categorized March."))
      end
      true
    end.returns(provider_success_response(round1), provider_success_response(round2))

    @assistant.respond_to(@user_message, assistant_message: @pending)

    assert_equal 2, seen_calls.size
    assert_equal "resp_1", seen_calls.second[:previous_response_id]
    assert_equal [ "Skip transfers and only do March" ], seen_calls.second[:function_results].first[:steering_messages]

    @pending.reload
    steer.reload
    continuation = @chat.thread_messages.last

    assert @pending.complete?
    assert_nil @pending.progress
    assert_equal "Found 411 uncategorized transactions.", @pending.content
    assert steer.complete?
    assert_not_equal @pending.id, continuation.id
    assert continuation.complete?
    assert_nil continuation.progress
    assert_equal "Skipped transfers and categorized March.", continuation.content
    assert_empty @chat.queued_steering_messages

    assert_equal [ @user_message.id, @pending.id, steer.id, continuation.id ], @chat.thread_messages.last(4).map(&:id)
  end

  test "steers between tool rounds before any words were streamed without leaving an empty bubble" do
    @pending.started!
    tool_req = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "call_1", call_id: "call_1", function_name: "create_rule", function_args: { merchant: "Rappi" }.to_json
    )
    round1 = Provider::LlmConcept::ChatResponse.new(
      id: "resp_1", model: "claude-sonnet-4-6",
      messages: [],
      function_requests: [ tool_req ]
    )
    round2 = Provider::LlmConcept::ChatResponse.new(
      id: "resp_2", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m2", output_text: "Only checked March.") ],
      function_requests: []
    )

    steer = nil
    MerchantRuleTool.any_instance.stubs(:call).with do |_params|
      steer = @chat.post_user_message(content: "Only March", ai_model: "claude-sonnet-4-6")
      true
    end.returns({ created: true })

    round = 0
    @provider.stubs(:chat_response).with do |_prompt, **kwargs|
      round += 1
      kwargs[:streamer].call(chunk("output_text", "Only checked March.")) if round == 2
      true
    end.returns(provider_success_response(round1), provider_success_response(round2))

    @assistant.respond_to(@user_message, assistant_message: @pending)

    assert @pending.reload.complete?
    assert steer.reload.complete?
    assert_equal "Only checked March.", @pending.content
    assert_equal 1, @chat.messages.where(type: "AssistantMessage").count
    assert_equal [ @user_message.id, steer.id, @pending.id ], @chat.thread_messages.last(3).map(&:id)
  end

  test "continues the same running reply when a steer arrives while writing the final non-tool answer" do
    @pending.started!
    round1 = Provider::LlmConcept::ChatResponse.new(
      id: "resp_1", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "Pay the car loan first.") ],
      function_requests: []
    )
    round2 = Provider::LlmConcept::ChatResponse.new(
      id: "resp_2", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m2", output_text: "For credit cards only, pay Sapphire first.") ],
      function_requests: []
    )

    steer = nil
    seen_calls = []
    round = 0
    @provider.stubs(:chat_response).with do |prompt, **kwargs|
      round += 1
      seen_calls << { prompt: prompt, previous_response_id: kwargs[:previous_response_id] }
      if round == 1
        kwargs[:streamer].call(chunk("output_text", "Pay the car loan first."))
        steer = @chat.post_user_message(content: "Ignore the car loan, only cards", ai_model: "claude-sonnet-4-6")
      else
        kwargs[:streamer].call(chunk("output_text", "For credit cards only, pay Sapphire first."))
      end
      true
    end.returns(provider_success_response(round1), provider_success_response(round2))

    assert_no_enqueued_jobs only: AssistantResponseJob do
      @assistant.respond_to(@user_message, assistant_message: @pending)
    end

    assert_equal [
      { prompt: "Make a rule for Rappi", previous_response_id: nil },
      { prompt: "Ignore the car loan, only cards", previous_response_id: "resp_1" }
    ], seen_calls

    continuation = @chat.thread_messages.last
    assert @pending.reload.complete?
    assert steer.reload.complete?
    assert continuation.complete?
    assert_equal "Pay the car loan first.", @pending.content
    assert_equal "For credit cards only, pay Sapphire first.", continuation.content
    assert_equal "resp_2", @chat.reload.latest_assistant_response_id
    assert_empty @chat.queued_steering_messages
    assert_equal [ @user_message.id, @pending.id, steer.id, continuation.id ], @chat.thread_messages.last(4).map(&:id)
  end

  test "continues final-step steering with reloaded chronological history on non-Responses providers" do
    @pending.started!
    @provider.stubs(:supports_responses_endpoint?).returns(false)
    round1 = Provider::LlmConcept::ChatResponse.new(
      id: "msg_1", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "First answer.") ],
      function_requests: []
    )
    round2 = Provider::LlmConcept::ChatResponse.new(
      id: "msg_2", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m2", output_text: "Steered answer.") ],
      function_requests: []
    )

    seen_histories = []
    round = 0
    @provider.stubs(:chat_response).with do |_prompt, **kwargs|
      round += 1
      seen_histories << kwargs[:messages]
      if round == 1
        kwargs[:streamer].call(chunk("output_text", "First answer."))
        @chat.post_user_message(content: "Narrow to March", ai_model: "claude-sonnet-4-6")
      else
        kwargs[:streamer].call(chunk("output_text", "Steered answer."))
      end
      true
    end.returns(provider_success_response(round1), provider_success_response(round2))

    @assistant.respond_to(@user_message, assistant_message: @pending)

    assert_equal 2, seen_histories.size
    assert_equal [
      { role: "user", content: "Make a rule for Rappi" },
      { role: "assistant", content: "First answer." },
      { role: "user", content: "Narrow to March" }
    ], seen_histories.second.last(3)
  end

  test "error before taking waiting steering messages in promotes them to the thread so Retry answers from them" do
    @pending.started!
    boom = StandardError.new("provider error")
    steer = nil
    @provider.stubs(:chat_response).with do |_prompt, **_kwargs|
      steer = @chat.post_user_message(content: "Skip transfers", ai_model: "claude-sonnet-4-6")
      true
    end.returns(provider_error_response(boom))

    @assistant.respond_to(@user_message, assistant_message: @pending)

    assert_not AssistantMessage.exists?(@pending.id)
    assert steer.reload.complete?
    assert_empty @chat.queued_steering_messages
    assert @chat.reload.error.present?
    assert @chat.needs_assistant_response?
    assert_equal steer.id, @chat.thread_messages.last.id

    assert_enqueued_with(job: AssistantResponseJob) do
      @chat.retry_last_message!
    end
  end

  test "OpenAI Responses retry after pre-take failure sends original prompt and promoted steers in chronological order" do
    @chat.messages.destroy_all
    @chat.messages.create!(
      type: "UserMessage",
      content: "Earlier question",
      ai_model: "gpt-4.1",
      skip_auto_ask: true,
      created_at: 2.minutes.ago
    )
    @chat.messages.create!(
      type: "AssistantMessage",
      content: "Earlier answer",
      ai_model: "gpt-4.1",
      status: :complete,
      created_at: 1.minute.ago
    )
    @chat.update!(latest_assistant_response_id: "resp_prev")

    original = @chat.messages.create!(
      type: "UserMessage",
      content: "Categorize all March transactions",
      ai_model: "gpt-4.1",
      skip_auto_ask: true
    )
    first_pending = AssistantMessage.create!(
      chat: @chat,
      content: "",
      ai_model: "gpt-4.1",
      status: :pending
    )
    first_pending.started!

    boom = StandardError.new("provider error")
    steer1 = nil
    steer2 = nil
    @provider.stubs(:chat_response).with do |_prompt, **_kwargs|
      steer1 = @chat.post_user_message(content: "Skip transfers", ai_model: "gpt-4.1")
      steer2 = @chat.post_user_message(content: "Only card accounts", ai_model: "gpt-4.1")
      true
    end.returns(provider_error_response(boom))

    @assistant.respond_to(original, assistant_message: first_pending)

    assert steer1.reload.complete?
    assert steer2.reload.complete?
    assert_equal "resp_prev", @chat.reload.latest_assistant_response_id

    @chat.retry_last_message!
    retry_pending = @chat.in_progress_assistant_message
    retry_pending.started!
    late_steer = @chat.post_user_message(content: "Exclude pending charges", ai_model: "gpt-4.1")

    seen_calls = []
    retry_reply = Provider::LlmConcept::ChatResponse.new(
      id: "resp_retry", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "Categorized March card charges.") ],
      function_requests: []
    )
    @provider.unstub(:chat_response)
    @provider.stubs(:chat_response).with do |prompt, **kwargs|
      seen_calls << {
        prompt: prompt,
        steering_messages: kwargs[:steering_messages],
        previous_response_id: kwargs[:previous_response_id]
      }
      kwargs[:streamer].call(chunk("output_text", "Categorized March card charges."))
      true
    end.returns(provider_success_response(retry_reply))

    @assistant.respond_to(steer2, assistant_message: retry_pending)

    assert_equal 1, seen_calls.size
    assert_equal "resp_prev", seen_calls.first[:previous_response_id]
    assert_equal "Categorize all March transactions", seen_calls.first[:prompt]
    assert_equal [ "Skip transfers", "Only card accounts", "Exclude pending charges" ], seen_calls.first[:steering_messages]

    serialized = Provider::Openai::ChatConfig.new(
      steering_messages: seen_calls.first[:steering_messages]
    ).build_input(prompt: seen_calls.first[:prompt])
    assert_equal [
      { role: "user", content: "Categorize all March transactions" },
      { role: "user", content: "Skip transfers" },
      { role: "user", content: "Only card accounts" },
      { role: "user", content: "Exclude pending charges" }
    ], serialized

    assert late_steer.reload.complete?
    assert retry_pending.reload.complete?
    assert_equal "resp_retry", @chat.reload.latest_assistant_response_id
  end

  test "split-steer continuation failure after a tool call keeps the pre-turn latest_assistant_response_id" do
    @chat.update!(latest_assistant_response_id: "resp_prev")
    @pending.started!

    tool_req = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "call_1", call_id: "call_1", function_name: "create_rule", function_args: { merchant: "Rappi" }.to_json
    )
    round1 = Provider::LlmConcept::ChatResponse.new(
      id: "resp_tool_1", model: "claude-sonnet-4-6",
      messages: [ Provider::LlmConcept::ChatMessage.new(id: "m1", output_text: "Found 411 uncategorized transactions.") ],
      function_requests: [ tool_req ]
    )

    MerchantRuleTool.any_instance.stubs(:call).with do |_params|
      @chat.post_user_message(content: "Skip transfers", ai_model: "claude-sonnet-4-6")
      true
    end.returns({ created: true })

    round = 0
    @provider.stubs(:chat_response).with do |_prompt, **kwargs|
      round += 1
      if round == 1
        kwargs[:streamer].call(chunk("output_text", "Found 411 uncategorized transactions."))
      else
        kwargs[:streamer].call(chunk("output_text", "Skipping transfers..."))
      end
      true
    end.returns(
      provider_success_response(round1),
      provider_error_response(StandardError.new("stream interrupted"))
    )

    @assistant.respond_to(@user_message, assistant_message: @pending)

    continuation = @chat.thread_messages.last
    assert @pending.reload.complete?
    assert_not_equal @pending.id, continuation.id
    assert continuation.failed?
    assert_equal "Skipping transfers...", continuation.content
    assert_equal "resp_prev", @chat.reload.latest_assistant_response_id
    assert @chat.error.present?
  end

  private
    def chunk(type, data)
      Provider::LlmConcept::ChatStreamChunk.new(type: type, data: data, usage: nil)
    end

    def snapshot(message)
      fresh = AssistantMessage.find(message.id)
      { status: fresh.status, progress: fresh.progress, content: fresh.content }
    end
end
