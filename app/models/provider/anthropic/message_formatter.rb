class Provider::Anthropic::MessageFormatter
  # Builds the `messages` array Anthropic expects.
  #
  # Inputs:
  # - prompt: text of the current user turn, sent alone when there is no history
  # - messages: the chat history the assistant fit to its budget, in the OpenAI
  #   shape (role "user" | "assistant" | "tool"; tool_calls paired to tool
  #   results by tool_call_id), the current user turn last. A system message,
  #   such as the chat's summary, which leads it, becomes the first user turn,
  #   so the cached system prompt stays the same as the summary grows.
  # - function_results: tool-result entries for the in-flight follow-up call
  #   (the responder feeds these back after executing the tool_use blocks
  #   returned by the previous requests, tagging each with its :round and the
  #   :assistant_content of the reply that asked for it)
  def initialize(prompt:, messages: [], function_results: [], steering_messages: [])
    @prompt = prompt
    @messages = Array(messages)
    @function_results = function_results
    @steering_messages = Array(steering_messages).select(&:present?)
  end

  def build
    built = history_turns
    if built.empty?
      built = []
      built << { role: "user", content: @prompt.to_s } if @prompt.present? || @steering_messages.empty?
      @steering_messages.each { |text| built << { role: "user", content: text } }
    end

    # One assistant tool_use turn plus its user tool_result turn per round, in
    # order, so each follow-up request extends the previous one and prompt
    # caching keeps working. The turn goes back as the model returned it when
    # in hand, so a thinking model gets its thinking blocks back.
    Assistant::Responder.group_by_round(@function_results).each do |round_results|
      turn = round_results.first[:assistant_content].presence || round_results.map { |fr| tool_use_block_from_result(fr) }
      built << { role: "assistant", content: turn }
      user_blocks = round_results.map { |fr| tool_result_block(fr) }
      Array(round_results.first[:steering_messages]).each do |steer_text|
        user_blocks << { type: "text", text: steer_text } if steer_text.present?
      end
      built << { role: "user", content: user_blocks }
    end

    built
  end

  private
    def history_turns
      turns = []
      results = []
      sent_ids = []

      @messages.each do |message|
        case message[:role].to_s
        when "system", "user"
          turns << { role: "user", content: message[:content].to_s } if message[:content].present?
        when "assistant"
          blocks, ids = assistant_blocks(message)
          next if blocks.empty?

          turns << { role: "assistant", content: blocks }
          sent_ids = ids
          results = []
          # Anthropic requires a user turn of matching tool_result blocks right
          # after an assistant turn that used tools.
          turns << { role: "user", content: results } if ids.any?
        when "tool"
          id = message[:tool_call_id].to_s
          results << { type: "tool_result", tool_use_id: id, content: serialize_output(message[:content]) } if sent_ids.include?(id)
        end
      end

      # The conversation must open with a user turn. With no summary ahead of
      # them, the turns before the oldest user turn kept are left out.
      turns.drop_while { |turn| turn[:role] == "assistant" || turn[:content].is_a?(Array) }
    end

    # tool_use id is required; calls without one are skipped, with their
    # results, rather than sending `id: nil` and getting rejected by Anthropic.
    def assistant_blocks(message)
      calls = Array(message[:tool_calls]).select { |call| call[:id].present? }
      blocks = calls.map do |call|
        { type: "tool_use", id: call[:id], name: call.dig(:function, :name), input: parse_arguments(call.dig(:function, :arguments)) }
      end
      blocks << { type: "text", text: message[:content].to_s } if message[:content].present?
      [ blocks, calls.map { |call| call[:id].to_s } ]
    end

    def tool_use_block_from_result(function_result)
      {
        type: "tool_use",
        id: function_result[:call_id],
        name: function_result[:name],
        input: parse_arguments(function_result[:arguments])
      }
    end

    def tool_result_block(function_result)
      {
        type: "tool_result",
        tool_use_id: function_result[:call_id],
        content: serialize_output(function_result[:output])
      }
    end

    # Anthropic's Messages API requires `tool_use.input` to be a JSON object
    # (map). Normalize any non-Hash result to `{}` so corrupt or legacy
    # ToolCall::Function records can't produce a payload Anthropic rejects.
    def parse_arguments(arguments)
      parsed =
        case arguments
        when nil then {}
        when Hash then arguments
        when String
          return {} if arguments.blank?
          JSON.parse(arguments)
        else arguments
        end

      parsed.is_a?(Hash) ? parsed : {}
    rescue JSON::ParserError
      {}
    end

    def serialize_output(output)
      case output
      when nil then ""
      when String then output
      else output.to_json
      end
    end
end
