require "test_helper"

class Assistant::ProvidedTest < ActiveSupport::TestCase
  setup do
    @assistant = Assistant::Builtin.for_chat(chats(:two))
    @custom_openai = mock("custom_openai")
    @custom_openai.stubs(:supports_model?).returns(true)
    @anthropic = mock("anthropic")
    @anthropic.stubs(:supports_model?).with("claude-sonnet-4-6").returns(true)
    @anthropic.stubs(:supports_model?).with("gpt-4.1").returns(false)
    Provider::Registry.stubs(:openai).returns(@custom_openai)
    Provider::Registry.stubs(:anthropic).returns(@anthropic)
  end

  test "routes to the selected provider before a custom OpenAI endpoint that accepts any model" do
    Setting.stubs(:llm_provider).returns("anthropic")

    assert_same @anthropic, @assistant.get_model_provider("claude-sonnet-4-6")
  end

  test "falls back to the other provider when the selected one doesn't support the model" do
    Setting.stubs(:llm_provider).returns("anthropic")

    assert_same @custom_openai, @assistant.get_model_provider("gpt-4.1")
  end

  test "builds each provider once when falling back" do
    Setting.stubs(:llm_provider).returns("anthropic")
    Provider::Registry.expects(:anthropic).once.returns(@anthropic)
    Provider::Registry.expects(:openai).once.returns(@custom_openai)

    assert_same @custom_openai, @assistant.get_model_provider("gpt-4.1")
  end

  test "keeps OpenAI first when it is selected" do
    Setting.stubs(:llm_provider).returns("openai")

    assert_same @custom_openai, @assistant.get_model_provider("claude-sonnet-4-6")
  end

  test "returns nil when no configured provider supports the model" do
    Setting.stubs(:llm_provider).returns("anthropic")
    Provider::Registry.stubs(:openai).returns(nil)

    assert_nil @assistant.get_model_provider("gpt-4.1")
  end

  test "routes models to their configured provider when custom OpenAI gateway and native Anthropic are both configured with llm_provider=openai" do
    Provider::Registry.unstub(:openai)
    Provider::Registry.unstub(:anthropic)

    stub_request(:get, "https://gateway.example.test/v1/models")
      .to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          data: [
            { id: "gemini-4-neon-high", owned_by: "antigravity" },
            { id: "claude-opus-5-5-high", owned_by: "antigravity" }
          ]
        }.to_json
      )

    with_env_overrides(
      OPENAI_ACCESS_TOKEN: "gw-secret",
      OPENAI_URI_BASE: "https://gateway.example.test/v1",
      OPENAI_MODEL: "gemini-4-neon-high",
      ANTHROPIC_ACCESS_TOKEN: "sk-ant-secret",
      ANTHROPIC_BASE_URL: nil,
      ANTHROPIC_MODEL: "claude-sonnet-4-6"
    ) do
      Setting.stubs(:llm_provider).returns("openai")

      assert_instance_of Provider::Anthropic, Assistant::Provided.provider_for_model("claude-sonnet-4-6")
      assert_instance_of Provider::Anthropic, Assistant::Provided.provider_for_model("claude-opus-4-6")
      assert_instance_of Provider::Openai, Assistant::Provided.provider_for_model("gemini-4-neon-high")
      assert_instance_of Provider::Openai, Assistant::Provided.provider_for_model("claude-opus-5-5-high")
      assert_nil Assistant::Provided.provider_for_model("model-no-longer-offered")
    end
  end

  test "routes models to their configured provider when native Anthropic and custom OpenAI gateway are both configured with llm_provider=anthropic" do
    Provider::Registry.unstub(:openai)
    Provider::Registry.unstub(:anthropic)

    stub_request(:get, "https://gateway.example.test/v1/models")
      .to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          data: [
            { id: "gemini-4-neon-high", owned_by: "antigravity" },
            { id: "claude-opus-5-5-high", owned_by: "antigravity" }
          ]
        }.to_json
      )

    with_env_overrides(
      OPENAI_ACCESS_TOKEN: "gw-secret",
      OPENAI_URI_BASE: "https://gateway.example.test/v1",
      OPENAI_MODEL: "gemini-4-neon-high",
      ANTHROPIC_ACCESS_TOKEN: "sk-ant-secret",
      ANTHROPIC_BASE_URL: nil,
      ANTHROPIC_MODEL: "claude-sonnet-4-6"
    ) do
      Setting.stubs(:llm_provider).returns("anthropic")

      assert_instance_of Provider::Openai, Assistant::Provided.provider_for_model("claude-opus-5-5-high")
      assert_instance_of Provider::Openai, Assistant::Provided.provider_for_model("gemini-4-neon-high")
      assert_instance_of Provider::Anthropic, Assistant::Provided.provider_for_model("claude-sonnet-4-6")
      assert_nil Assistant::Provided.provider_for_model("model-no-longer-offered")
    end
  end
end
