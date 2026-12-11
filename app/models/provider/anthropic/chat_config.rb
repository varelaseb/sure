class Provider::Anthropic::ChatConfig
  def initialize(
    prompt:,
    instructions: nil,
    functions: [],
    function_results: [],
    steering_messages: [],
    tool_choice: nil,
    messages: [],
    default_max_tokens: 4096,
    reasoning_effort: nil,
    thinking_summary: false
  )
    @prompt = prompt
    @instructions = instructions
    @functions = functions
    @function_results = function_results
    @steering_messages = steering_messages
    @tool_choice = tool_choice
    @messages = messages
    @default_max_tokens = default_max_tokens
    @reasoning_effort = reasoning_effort
    @thinking_summary = thinking_summary
  end

  def build_request(model:)
    params = {
      model: model,
      max_tokens: @default_max_tokens,
      messages: build_messages
    }

    # Effort in the form the model takes: Claude 4.6 and later think at it with adaptive thinking on
    # (Sonnet 4.6, the default, thinks not at all without it); Opus 4.5 takes effort alone; any other
    # model takes no effort and is asked for none. Unset sends neither.
    case @reasoning_effort && effort_form(model)
    when :adaptive
      params[:thinking] = @thinking_summary ? { type: "adaptive", display_: "summarized" } : { type: "adaptive" }
      params[:output_config] = { effort: @reasoning_effort }
    when :effort_only
      params[:output_config] = { effort: @reasoning_effort }
    end

    system_blocks = build_system_blocks
    params[:system_] = system_blocks if system_blocks.present?

    tool_blocks = build_tools
    if tool_blocks.present?
      params[:tools] = tool_blocks
      # Forbidding further tool calls still requires sending the tool
      # definitions — the API rejects messages containing tool_use/tool_result
      # blocks when no tools are defined.
      params[:tool_choice] = { type: "none" } if @tool_choice == :none
    end

    params
  end

  private
    # Family then version, as in claude-opus-4-5 or a platform id such as us.anthropic.claude-opus-4-5-20251101-v1:0;
    # a minor is one or two digits, so a date suffix (claude-opus-4-20250514) reads as 4.0.
    MODEL_VERSION = /claude-(opus|sonnet|haiku|fable|mythos)-(\d+)(?:-(\d{1,2}))?(?!\d)/

    def effort_form(model)
      match = MODEL_VERSION.match(model.to_s)
      return unless match

      version = [ match[2].to_i, match[3].to_i ]
      if (version <=> [ 4, 6 ]) >= 0
        :adaptive
      elsif match[1] == "opus" && version == [ 4, 5 ]
        :effort_only
      end
    end

    def build_messages
      Provider::Anthropic::MessageFormatter.new(
        prompt: @prompt,
        messages: @messages,
        function_results: @function_results,
        steering_messages: @steering_messages
      ).build
    end

    def build_system_blocks
      return nil if @instructions.blank?

      # System prompts are cached aggressively — they rarely change within a session
      # and re-using them via prompt caching cuts input cost ~10x on cache hits.
      [
        {
          type: "text",
          text: @instructions,
          cache_control: { type: "ephemeral" }
        }
      ]
    end

    def build_tools
      return [] if @functions.blank?

      tools = @functions.map do |fn|
        {
          name: fn[:name],
          description: fn[:description],
          input_schema: anthropic_input_schema(fn[:params_schema])
        }
      end

      # Cache tool definitions alongside the system prompt: same TTL behaviour and
      # they almost never change between turns.
      tools.last[:cache_control] = { type: "ephemeral" } if tools.any?

      tools
    end

    # OpenAI strict schemas frequently include `additionalProperties: false`, which
    # Anthropic also accepts. The shapes are otherwise JSON Schema 2020-12 compatible.
    # `strict` is OpenAI-only and must not be forwarded — strip both symbol and
    # string keys so we don't leak it when a caller hands us a JSON-decoded hash.
    def anthropic_input_schema(schema)
      schema = schema.deep_dup
      if schema.is_a?(Hash)
        schema.delete(:strict)
        schema.delete("strict")
      end
      schema
    end
end
