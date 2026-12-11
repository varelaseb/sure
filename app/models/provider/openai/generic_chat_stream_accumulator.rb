class Provider::Openai::GenericChatStreamAccumulator
  StreamError = Data.define(:message, :code, :details)

  attr_reader :usage, :error

  def self.extract_error(payload)
    return nil unless payload.is_a?(Hash)
    return nil unless payload["error"].present? || payload["type"] == "error"

    raw_error = payload["error"]
    message = if raw_error.is_a?(Hash)
      raw_error["message"].presence
    elsif raw_error.is_a?(String)
      raw_error.presence
    end
    message ||= payload["message"].presence || "OpenAI-compatible stream returned an error"

    code = if raw_error.is_a?(Hash)
      raw_error["code"].presence || raw_error["type"].presence
    else
      payload["code"].presence
    end

    StreamError.new(message: message, code: code, details: payload)
  end

  def self.format_error_message(stream_error)
    return nil unless stream_error

    code_suffix = stream_error.code.present? ? " [#{stream_error.code}]" : ""
    "OpenAI-compatible stream returned an error#{code_suffix}: #{stream_error.message}"
  end

  def initialize(default_model: nil)
    @default_model = default_model
    @response_id = nil
    @response_model = nil
    @content = +""
    @tool_calls = {}
    @usage = nil
    @error = nil
    @in_reasoning = false
    @received_chunks = false
  end

  def received_chunks?
    @received_chunks
  end

  def error?
    !@error.nil?
  end

  def error_message
    self.class.format_error_message(@error)
  end

  # Consumes one parsed SSE chunk from `/v1/chat/completions` and returns
  # live ChatStreamChunk objects to emit immediately.
  def consume(chunk)
    return [] unless chunk.is_a?(Hash)

    @received_chunks = true
    capture_metadata(chunk)

    stream_error = self.class.extract_error(chunk)
    if stream_error
      @error = stream_error
      return [ Chunk.new(type: "error", data: stream_error, usage: @usage) ]
    end

    delta = extract_delta(chunk)
    return [] unless delta

    emitted = []

    reasoning = extract_reasoning_delta(delta)
    if reasoning
      unless @in_reasoning
        @in_reasoning = true
        emitted << Chunk.new(type: "thinking_summary_part", data: nil, usage: nil)
      end
      emitted << Chunk.new(type: "thinking_summary", data: reasoning, usage: nil)
    end

    text = extract_text_delta(delta)
    if text
      @in_reasoning = false unless reasoning
      @content << text
      emitted << Chunk.new(type: "output_text", data: text, usage: nil)
    end

    if delta["tool_calls"].is_a?(Array) && delta["tool_calls"].any?
      @in_reasoning = false unless reasoning
      accumulate_tool_calls(delta["tool_calls"])
    end

    emitted
  end

  def to_response
    ChatResponse.new(
      id: @response_id,
      model: @response_model || @default_model,
      messages: build_messages,
      function_requests: build_function_requests
    )
  end

  private
    Chunk = Provider::LlmConcept::ChatStreamChunk
    ChatResponse = Provider::LlmConcept::ChatResponse
    ChatMessage = Provider::LlmConcept::ChatMessage
    ChatFunctionRequest = Provider::LlmConcept::ChatFunctionRequest

    def capture_metadata(chunk)
      @response_id = chunk["id"] if chunk["id"].present?
      @response_model = chunk["model"] if chunk["model"].present?
      @usage = chunk["usage"] if chunk["usage"].is_a?(Hash) && chunk["usage"].present?
    end

    def extract_delta(chunk)
      choices = chunk["choices"]
      choice = choices.is_a?(Array) ? choices.first : nil
      delta = choice.is_a?(Hash) ? choice["delta"] : nil
      delta if delta.is_a?(Hash)
    end

    def extract_reasoning_delta(delta)
      reasoning = delta["reasoning_content"]
      return reasoning if reasoning.is_a?(String) && !reasoning.empty?

      fallback = delta["reasoning"]
      return fallback if fallback.is_a?(String) && !fallback.empty?

      nil
    end

    def extract_text_delta(delta)
      content = delta["content"]
      return content if content.is_a?(String) && !content.empty?

      refusal = delta["refusal"]
      return refusal if refusal.is_a?(String) && !refusal.empty?

      nil
    end

    def accumulate_tool_calls(tool_call_deltas)
      tool_call_deltas.each do |tool_call|
        next unless tool_call.is_a?(Hash)

        index = resolve_tool_call_index(tool_call)
        entry = @tool_calls[index] ||= {
          id: nil,
          name: +"",
          arguments: +"",
          extra_content: nil
        }

        if tool_call["id"].is_a?(String) && !tool_call["id"].empty?
          entry[:id] = tool_call["id"]
        end

        fn = tool_call["function"]
        if fn.is_a?(Hash)
          name = fn["name"]
          entry[:name] << name if name.is_a?(String) && !name.empty?

          args = fn["arguments"]
          if args.is_a?(String) && !args.empty?
            entry[:arguments] << args
          elsif args.is_a?(Hash)
            entry[:arguments] << args.to_json
          end
        end

        extra = tool_call["extra_content"]
        if extra.is_a?(Hash) && extra.present?
          entry[:extra_content] = entry[:extra_content] ? entry[:extra_content].deep_merge(extra) : extra.deep_dup
        elsif extra.present?
          entry[:extra_content] ||= extra
        end
      end
    end

    def resolve_tool_call_index(tool_call)
      return tool_call["index"].to_i if tool_call.key?("index") && !tool_call["index"].nil?

      if tool_call["id"].present?
        existing = @tool_calls.find { |_, entry| entry[:id] == tool_call["id"] }
        return existing.first if existing

        return @tool_calls.keys.max ? @tool_calls.keys.max + 1 : 0
      end

      @tool_calls.keys.max || 0
    end

    def build_messages
      return [] if @content.blank?

      [
        ChatMessage.new(
          id: @response_id,
          output_text: @content
        )
      ]
    end

    def build_function_requests
      @tool_calls.keys.sort.map do |index|
        entry = @tool_calls[index]
        ChatFunctionRequest.new(
          id: entry[:id],
          call_id: entry[:id],
          function_name: entry[:name],
          function_args: entry[:arguments],
          extra_content: entry[:extra_content]
        )
      end
    end
end
