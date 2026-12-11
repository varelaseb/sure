require "test_helper"

class Assistant::BuiltinTest < ActiveSupport::TestCase
  include ProviderTestHelper

  class MerchantRuleTool < Assistant::Function
    def self.name = "create_rule"
    def self.description = "Creates a rule for a merchant"
    def progress_label(params = {}) = "Creating a rule for #{params['merchant']}"
    def call(params = {}) = { created: true, merchant: params["merchant"] }
  end

  setup do
    @chat = chats(:two)
    @user_message = @chat.messages.create!(
      type: "UserMessage",
      content: "Make a rule for Rappi",
      ai_model: "claude-sonnet-4-6"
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

  private
    def chunk(type, data)
      Provider::LlmConcept::ChatStreamChunk.new(type: type, data: data, usage: nil)
    end

    def snapshot(message)
      fresh = AssistantMessage.find(message.id)
      { status: fresh.status, progress: fresh.progress, content: fresh.content }
    end
end
