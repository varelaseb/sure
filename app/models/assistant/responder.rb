class Assistant::Responder
  ToolCallLimitError = Class.new(StandardError)
  EmptyResponseError = Class.new(StandardError)
  # Rounds, not calls: parallel calls in one round count once. Eight covers a
  # taxonomy lookup, a target lookup, an action, one hint-corrected retry, a
  # verification read and a summary, with margin. Override with
  # ASSISTANT_MAX_TOOL_CALL_ITERATIONS (low-resource hosts may want 2).
  DEFAULT_MAX_TOOL_CALL_ITERATIONS = 8

  # Splits in-flight function results into tool rounds, in order. #respond
  # tags each result with the :round that produced it; providers that rebuild
  # the in-flight history replay one tool-call message plus its results per
  # round, so every follow-up request extends the previous one instead of
  # rewriting it. Results without a :round tag form a single round.
  def self.group_by_round(function_results)
    function_results.chunk_while { |a, b| a[:round] == b[:round] }.to_a
  end

  # reply: the id the reply has at its model host's gate (AssistantMessage#gate_id).
  def initialize(message:, instructions:, function_tool_caller:, llm:, reply: nil)
    @message = message
    @instructions = instructions
    @function_tool_caller = function_tool_caller
    @llm = llm
    @reply = reply
  end

  def on(event_name, &block)
    listeners[event_name.to_sym] << block
  end

  def respond(previous_response_id: nil)
    response, response_has_text = request_response(previous_response_id: previous_response_id)
    any_response_has_text = response_has_text
    in_flight_function_results = []
    iteration = 0

    while response.function_requests.any?
      iteration += 1
      if iteration > max_tool_call_iterations
        raise ToolCallLimitError,
              "Assistant exceeded the tool-call limit of #{max_tool_call_iterations} for one response"
      end

      function_tool_calls = function_tool_caller.fulfill_requests(response.function_requests)
      function_results = function_tool_calls.map(&:to_result)
      # Tag each result with its round; see .group_by_round.
      in_flight_function_results.concat(function_results.map { |result| result.merge(round: iteration) })

      emit(:response, {
        id: response.id,
        function_tool_calls: function_tool_calls
      })

      # On the final permitted round the follow-up request forbids further
      # tool calls via tool_choice, so the model must answer in text with
      # whatever it has gathered instead of the turn dying in
      # ToolCallLimitError. The real tool definitions stay in the request —
      # Anthropic rejects messages containing tool blocks when no tools are
      # defined, so dropping the tool list is not an option.
      final_round = iteration == max_tool_call_iterations

      response, response_has_text = request_response(
        function_results: provider_preserves_response_context? ? function_results : in_flight_function_results.dup,
        previous_response_id: response.id,
        tool_choice: final_round ? :none : nil
      )
      any_response_has_text ||= response_has_text
    end

    raise EmptyResponseError, "Assistant returned neither text nor tool calls" unless any_response_has_text

    emit(:response, { id: response.id })
  end

  private
    attr_reader :message, :instructions, :function_tool_caller, :llm, :reply

    def request_response(function_results: [], previous_response_id: nil, tool_choice: nil)
      response_has_text = false

      leading_whitespace = +""

      streamer = proc do |chunk|
        # A whitespace-only chunk is real text (OpenAI streams the space before a number as its own chunk),
        # but a message cannot be saved with whitespace-only content, so hold leading whitespace back
        # until the first non-blank chunk arrives and emit it together with that chunk.
        if chunk.type == "output_text" && !chunk.data.to_s.empty?
          if response_has_text
            emit(:output_text, chunk.data)
          elsif chunk.data.blank?
            leading_whitespace << chunk.data
          else
            response_has_text = true
            emit(:output_text, leading_whitespace + chunk.data)
            leading_whitespace = +""
          end
        end
      end

      response = get_llm_response(
        streamer: streamer,
        function_results: function_results,
        previous_response_id: previous_response_id,
        tool_choice: tool_choice
      )

      response_has_text ||= response.messages.any? { |response_message| response_message.output_text.present? }
      [ response, response_has_text ]
    end

    def provider_preserves_response_context?
      llm.respond_to?(:supports_responses_endpoint?) && llm.supports_responses_endpoint?
    end

    def max_tool_call_iterations
      configured = Integer(ENV.fetch("ASSISTANT_MAX_TOOL_CALL_ITERATIONS", DEFAULT_MAX_TOOL_CALL_ITERATIONS).to_s, 10)
      configured.positive? ? configured : DEFAULT_MAX_TOOL_CALL_ITERATIONS
    rescue ArgumentError
      DEFAULT_MAX_TOOL_CALL_ITERATIONS
    end

    def get_llm_response(streamer:, function_results: [], previous_response_id: nil, tool_choice: nil)
      Usage.capture("ai_assistant_served_daily")
      # Built before the gate is held: compaction may make its own request through it.
      history = openai_messages_payload
      response = Ai::Sequencer.hold_for_chat(chat_endpoint, user: chat&.user, reply:, on_place: ->(waited) { emit(:request, waited) }) do
        llm.chat_response(
          message.content,
          model: message.ai_model,
          instructions: instructions,
          functions: function_tool_caller.function_definitions,
          function_results: function_results,
          tool_choice: tool_choice,
          messages: history,
          conversation_history: chat_message_records,
          streamer: streamer,
          previous_response_id: previous_response_id,
          session_id: chat_session_id,
          user_identifier: chat_user_identifier,
          family: message.chat&.user&.family,
          reasoning_effort: reasoning_effort
        )
      end

      unless response.success?
        raise response.error
      end

      response.data
    end

    def emit(event_name, payload = nil)
      listeners[event_name.to_sym].each { |block| block.call(payload) }
    end

    def listeners
      @listeners ||= Hash.new { |h, k| h[k] = [] }
    end

    def chat_session_id
      chat&.id&.to_s
    end

    def chat_user_identifier
      return unless chat&.user_id

      ::Digest::SHA256.hexdigest(chat.user_id.to_s)
    end

    def chat
      @chat ||= message.chat
    end

    def reasoning_effort
      return @reasoning_effort if defined?(@reasoning_effort)

      @reasoning_effort = Assistant::TokenBudget.reasoning_effort
    end

    def chat_endpoint
      return @chat_endpoint if defined?(@chat_endpoint)

      @chat_endpoint = Ai::Sequencer.chat_endpoint(chat&.user)
    end

    # Memoized fetch — both `chat_message_records` and `openai_messages_payload`
    # derive their shape from this one in-memory array so a single chat turn
    # fires one history query instead of two.
    def complete_chat_messages
      return @complete_chat_messages if defined?(@complete_chat_messages)

      @complete_chat_messages =
        if chat&.messages
          chat.messages
              .where(type: [ "UserMessage", "AssistantMessage" ], status: "complete")
              .includes(:tool_calls)
              .ordered
              .to_a
        else
          []
        end
    end

    # Raw Message records preceding the current turn — providers that build
    # their own native message shape (Anthropic) consume this directly so they
    # do not have to round-trip through the OpenAI-shaped payload below.
    def chat_message_records
      complete_chat_messages.reject { |m| m.id == message.id }
    end

    # The OpenAI-shaped history (role: "user" | "assistant" | "tool"; tool_call_id pairing)
    # Provider::Openai's generic chat path sends, fit to its history budget once per turn by
    # Assistant::HistoryCompactor. The Responses path chains history server-side and Anthropic
    # reads chat_message_records, so neither is compacted.
    def openai_messages_payload
      return @openai_messages_payload if defined?(@openai_messages_payload)

      groups = history_groups
      @openai_messages_payload =
        if chat && !provider_preserves_response_context? && llm.respond_to?(:max_history_tokens)
          Assistant::HistoryCompactor.new(
            chat: chat,
            groups: groups,
            max_tokens: llm.max_history_tokens(instructions: instructions),
            summarize: method(:summarize)
          ).call
        else
          groups.flat_map(&:messages)
        end
    end

    def history_groups
      complete_chat_messages.filter_map do |chat_message|
        if chat_message.tool_calls.any?
          messages = [ {
            role: chat_message.role,
            content: chat_message.content || "",
            tool_calls: chat_message.tool_calls.map(&:to_tool_call)
          } ]

          chat_message.tool_calls.map(&:to_result).each do |fn_result|
            # Handle nil explicitly to avoid serializing to "null"
            output = fn_result[:output]
            content = if output.nil?
              ""
            elsif output.is_a?(String)
              output
            else
              output.to_json
            end

            messages << {
              role: "tool",
              tool_call_id: fn_result[:call_id],
              content: content
            }
          end

          Assistant::HistoryCompactor::Group.new(at: chat_message.created_at, messages: messages)
        elsif !chat_message.content.blank?
          Assistant::HistoryCompactor::Group.new(
            at: chat_message.created_at,
            messages: [ { role: chat_message.role, content: chat_message.content || "" } ]
          )
        end
      end
    end

    # The summary is made by the chat's own provider and model, with no tools.
    def summarize(prompt, summary_instructions)
      response = Ai::Sequencer.hold_for_chat(chat_endpoint, user: chat&.user, reply:, on_place: ->(waited) { emit(:request, waited) }) do
        llm.chat_response(
          prompt,
          model: message.ai_model,
          instructions: summary_instructions,
          session_id: chat_session_id,
          user_identifier: chat_user_identifier,
          family: chat&.user&.family
        )
      end
      raise response.error unless response.success?

      response.data.messages.map(&:output_text).join("\n")
    end
end
