require "test_helper"

class Provider::Anthropic::ChatConfigTest < ActiveSupport::TestCase
  test "builds request with default max_tokens and prompt message" do
    config = Provider::Anthropic::ChatConfig.new(prompt: "hello")

    req = config.build_request(model: "claude-sonnet-4-6")

    assert_equal "claude-sonnet-4-6", req[:model]
    assert_equal 4096, req[:max_tokens]
    assert_equal [ { role: "user", content: "hello" } ], req[:messages]
    assert_nil req[:system_]
    assert_nil req[:tools]
  end

  test "honors caller-provided default_max_tokens" do
    config = Provider::Anthropic::ChatConfig.new(prompt: "hi", default_max_tokens: 8192)

    req = config.build_request(model: "claude-sonnet-4-6")

    assert_equal 8192, req[:max_tokens]
  end

  test "asks the model to think at the effort, and for no thinking or effort when unset" do
    with_effort = Provider::Anthropic::ChatConfig.new(prompt: "hi", reasoning_effort: "high").build_request(model: "claude-sonnet-4-6")
    without = Provider::Anthropic::ChatConfig.new(prompt: "hi").build_request(model: "claude-sonnet-4-6")

    assert_equal({ type: "adaptive" }, with_effort[:thinking])
    assert_equal({ effort: "high" }, with_effort[:output_config])
    assert_not without.key?(:thinking)
    assert_not without.key?(:output_config)
  end

  test "asks for effort in the form each model takes" do
    request = ->(model) { Provider::Anthropic::ChatConfig.new(prompt: "hi", reasoning_effort: "medium").build_request(model: model) }

    %w[claude-opus-4-6 claude-opus-4-8 claude-opus-5-5 claude-sonnet-5 claude-haiku-5-5 claude-fable-5-2 us.anthropic.claude-sonnet-4-6].each do |model|
      assert_equal({ type: "adaptive" }, request.(model)[:thinking], model)
      assert_equal({ effort: "medium" }, request.(model)[:output_config], model)
    end

    %w[claude-opus-4-5 claude-opus-4-5-20251101].each do |model|
      assert_not request.(model).key?(:thinking), model
      assert_equal({ effort: "medium" }, request.(model)[:output_config], model)
    end

    %w[claude-sonnet-4-5 claude-haiku-4-5-20251001 claude-opus-4-1 claude-opus-4-20250514 claude-3-7-sonnet-20250219].each do |model|
      assert_not request.(model).key?(:thinking), model
      assert_not request.(model).key?(:output_config), model
    end
  end

  test "asks for summarized thinking when thinking_summary is true on adaptive models with effort set" do
    req = Provider::Anthropic::ChatConfig.new(
      prompt: "hi",
      reasoning_effort: "medium",
      thinking_summary: true
    ).build_request(model: "claude-sonnet-4-6")

    assert_equal({ type: "adaptive", display_: "summarized" }, req[:thinking])
    assert_equal({ effort: "medium" }, req[:output_config])

    dumped, = ::Anthropic::Models::MessageCreateParams.dump_request(req)
    assert_equal({ type: "adaptive", display: "summarized" }, dumped[:thinking])
  end

  test "does not force thinking on when thinking_summary is true and reasoning_effort is unset" do
    req = Provider::Anthropic::ChatConfig.new(
      prompt: "hi",
      thinking_summary: true
    ).build_request(model: "claude-sonnet-4-6")

    assert_not req.key?(:thinking)
    assert_not req.key?(:output_config)
  end

  test "does not add thinking when thinking_summary is true on non-adaptive models" do
    opus_45 = Provider::Anthropic::ChatConfig.new(
      prompt: "hi",
      reasoning_effort: "medium",
      thinking_summary: true
    ).build_request(model: "claude-opus-4-5")
    sonnet_45 = Provider::Anthropic::ChatConfig.new(
      prompt: "hi",
      reasoning_effort: "medium",
      thinking_summary: true
    ).build_request(model: "claude-sonnet-4-5")

    assert_not opus_45.key?(:thinking)
    assert_equal({ effort: "medium" }, opus_45[:output_config])
    assert_not sonnet_45.key?(:thinking)
    assert_not sonnet_45.key?(:output_config)
  end

  test "wraps instructions as cacheable system block" do
    config = Provider::Anthropic::ChatConfig.new(prompt: "hi", instructions: "Be terse.")

    req = config.build_request(model: "claude-sonnet-4-6")

    assert_equal [ {
      type: "text",
      text: "Be terse.",
      cache_control: { type: "ephemeral" }
    } ], req[:system_]
  end

  test "converts function definitions to Anthropic tool blocks and caches the last one" do
    config = Provider::Anthropic::ChatConfig.new(
      prompt: "hi",
      functions: [
        {
          name: "get_net_worth",
          description: "Returns net worth",
          params_schema: { type: "object", properties: {}, required: [], additionalProperties: false },
          strict: true
        },
        {
          name: "get_accounts",
          description: "Returns accounts",
          params_schema: { type: "object", properties: {}, required: [], additionalProperties: false },
          strict: true
        }
      ]
    )

    req = config.build_request(model: "claude-sonnet-4-6")

    assert_equal 2, req[:tools].size
    assert_equal "get_net_worth", req[:tools][0][:name]
    assert_equal "Returns net worth", req[:tools][0][:description]
    assert_equal({ type: "object", properties: {}, required: [], additionalProperties: false }, req[:tools][0][:input_schema])
    assert_nil req[:tools][0][:cache_control]

    assert_equal({ type: "ephemeral" }, req[:tools][1][:cache_control])

    # Anthropic schemas must not carry the OpenAI-specific `strict` flag.
    req[:tools].each { |t| assert_not t[:input_schema].key?(:strict) }
  end

  test "maps tool_choice :none to the Anthropic tool_choice param when tools are present" do
    config = Provider::Anthropic::ChatConfig.new(
      prompt: "hi",
      functions: [
        {
          name: "get_net_worth",
          description: "Returns net worth",
          params_schema: { type: "object", properties: {}, required: [], additionalProperties: false },
          strict: true
        }
      ],
      tool_choice: :none
    )

    req = config.build_request(model: "claude-sonnet-4-6")

    # Tool definitions must remain in the request — the API rejects messages
    # containing tool blocks when no tools are defined.
    assert_equal 1, req[:tools].size
    assert_equal({ type: "none" }, req[:tool_choice])
  end

  test "omits tool_choice when no tools are present" do
    config = Provider::Anthropic::ChatConfig.new(prompt: "hi", tool_choice: :none)

    req = config.build_request(model: "claude-sonnet-4-6")

    assert_nil req[:tools]
    assert_nil req[:tool_choice]
  end

  test "omits tool_choice when tool_choice is nil" do
    config = Provider::Anthropic::ChatConfig.new(
      prompt: "hi",
      functions: [
        {
          name: "get_net_worth",
          description: "Returns net worth",
          params_schema: { type: "object", properties: {}, required: [], additionalProperties: false },
          strict: true
        }
      ]
    )

    req = config.build_request(model: "claude-sonnet-4-6")

    assert_equal 1, req[:tools].size
    assert_nil req[:tool_choice]
  end

  test "strips both symbol and string-keyed `strict` flags from input_schema" do
    config = Provider::Anthropic::ChatConfig.new(
      prompt: "hi",
      functions: [
        {
          name: "fn_with_string_strict",
          description: "schema arrived from JSON.parse with string keys",
          params_schema: {
            "type" => "object",
            "properties" => {},
            "required" => [],
            "additionalProperties" => false,
            "strict" => true
          },
          strict: true
        }
      ]
    )

    req = config.build_request(model: "claude-sonnet-4-6")

    schema = req[:tools].first[:input_schema]
    assert_not schema.key?(:strict)
    assert_not schema.key?("strict")
  end
end
