class Provider::Anthropic::ChatParser
  Error = Class.new(StandardError)

  def initialize(message)
    @message = message
  end

  def parsed
    ChatResponse.new(
      id: response_id,
      model: response_model,
      messages: messages,
      function_requests: function_requests,
      assistant_content: assistant_content
    )
  end

  private
    ChatResponse = Provider::LlmConcept::ChatResponse
    ChatMessage = Provider::LlmConcept::ChatMessage
    ChatFunctionRequest = Provider::LlmConcept::ChatFunctionRequest

    attr_reader :message

    def response_id
      message.id
    end

    def response_model
      message.model.to_s
    end

    def messages
      text_blocks = content_blocks.select { |block| block_type(block) == :text }
      return [] if text_blocks.empty?

      [
        ChatMessage.new(
          id: response_id,
          output_text: text_blocks.map { |b| block_value(b, :text) }.compact.join("\n")
        )
      ]
    end

    def function_requests
      content_blocks
        .select { |block| block_type(block) == :tool_use }
        .map do |block|
          ChatFunctionRequest.new(
            id: block_value(block, :id),
            call_id: block_value(block, :id),
            function_name: block_value(block, :name),
            function_args: tool_args(block)
          )
        end
    end

    # The reply as an assistant turn to send back, its thinking blocks and their signatures
    # unchanged: a thinking model needs them in the tool round that follows.
    def assistant_content
      content_blocks.filter_map do |block|
        case block_type(block)
        when :thinking
          { type: "thinking", thinking: block_value(block, :thinking).to_s, signature: block_value(block, :signature) }
        when :redacted_thinking
          { type: "redacted_thinking", data: block_value(block, :data) }
        when :text
          text = block_value(block, :text).to_s
          { type: "text", text: text } if text.present?
        when :tool_use
          { type: "tool_use", id: block_value(block, :id), name: block_value(block, :name), input: tool_input(block) }
        end
      end
    end

    # The tool call's arguments as a JSON string. A streamed tool_use carries its input as the
    # raw JSON string, empty when it takes no arguments, so empty becomes an empty object.
    def tool_args(block)
      input = block_value(block, :input)
      input.is_a?(String) ? input.presence || "{}" : (input || {}).to_json
    end

    # Raw input that is not valid JSON, such as one cut off at max_tokens, replays as an empty
    # object; function_args keeps the raw string, so the tool caller answers the model with its
    # invalid-arguments error.
    def tool_input(block)
      JSON.parse(tool_args(block))
    rescue JSON::ParserError
      {}
    end

    def content_blocks
      Array(message.content)
    end

    def block_type(block)
      raw = block.respond_to?(:type) ? block.type : block[:type] || block["type"]
      raw.to_s.to_sym
    end

    def block_value(block, key)
      if block.respond_to?(key)
        block.public_send(key)
      elsif block.is_a?(Hash)
        block[key] || block[key.to_s]
      end
    end
end
