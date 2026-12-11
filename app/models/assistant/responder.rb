class Assistant::Responder
  EmptyResponseError = Class.new(StandardError)
  # Rounds, not calls: parallel calls in one round count once. A backstop, not
  # a working limit: a frontier model told a tight budget stops early, and work
  # such as categorizing a dozen transactions takes many rounds. Override with
  # ASSISTANT_MAX_TOOL_CALL_ITERATIONS (low-resource hosts may want 2).
  DEFAULT_MAX_TOOL_CALL_ITERATIONS = 40

  def self.max_tool_call_iterations
    configured = Integer(ENV.fetch("ASSISTANT_MAX_TOOL_CALL_ITERATIONS", DEFAULT_MAX_TOOL_CALL_ITERATIONS).to_s, 10)
    configured.positive? ? configured : DEFAULT_MAX_TOOL_CALL_ITERATIONS
  rescue ArgumentError
    DEFAULT_MAX_TOOL_CALL_ITERATIONS
  end

  # Splits in-flight function results into tool rounds, in order. #respond
  # tags each result with the :round that produced it; providers that rebuild
  # the in-flight history replay one tool-call message plus its results per
  # round, so every follow-up request extends the previous one instead of
  # rewriting it. Results without a :round tag form a single round.
  def self.group_by_round(function_results)
    function_results.chunk_while { |a, b| a[:round] == b[:round] }.to_a
  end

  # reply: the id the reply has at its model host's gate (AssistantMessage#gate_id).
  # model: the resolved chat model for this turn (the thread's pinned model when
  # supported, otherwise Chat.default_model), used for every request of the answer.
  def initialize(message:, model:, instructions:, function_tool_caller:, llm:, reply: nil, take_steering_messages: nil)
    @message = message
    @model = model
    @instructions = instructions
    @function_tool_caller = function_tool_caller
    @llm = llm
    @reply = reply
    @take_steering_messages = take_steering_messages
  end

  def on(event_name, &block)
    listeners[event_name.to_sym] << block
  end

  def respond(previous_response_id: nil)
    current_prompt, pending_steering_texts = initial_prompt_and_steering
    active_message = message
    current_previous_response_id = previous_response_id
    finished_under_lock = false

    # Take in steering messages that arrived before the first model request starts.
    if (initial_intake = consume_steering(finish_if_empty: false))
      initial_texts = steering_texts_from(initial_intake)
      if initial_texts.any?
        pending_steering_texts.concat(initial_texts)
        active_message = latest_steering_message_from(initial_intake) || active_message
        reset_history_cache!
      end
    end

    loop do
      response, response_has_text = request_response(
        prompt: current_prompt,
        steering_messages: provider_preserves_response_context? ? pending_steering_texts : [],
        previous_response_id: current_previous_response_id
      )
      current_bubble_has_text = response_has_text
      in_flight_function_results = []
      iteration = 0

      while response.function_requests.any?
        iteration += 1
        # The final request already forbade tools; an endpoint that ignores that gets no more rounds.
        if iteration > max_tool_call_iterations
          emit(:output_text, I18n.t("assistant.responder.round_limit")) unless current_bubble_has_text
          current_bubble_has_text = true
          break
        end

        function_tool_calls = function_tool_caller.fulfill_requests(
          response.function_requests,
          message: active_message,
          on_step: ->(label) { emit(:progress, label) }
        )
        function_results = with_rounds_left(function_tool_calls.map(&:to_result), max_tool_call_iterations - iteration)

        emit(:response, {
          id: response.id,
          function_tool_calls: function_tool_calls
        })

        # Take in waiting steering messages right after tool execution finishes,
        # before issuing the next model request.
        round_steering_texts = []
        if (round_intake = consume_steering(finish_if_empty: false))
          round_steering_texts = steering_texts_from(round_intake)
          active_message = latest_steering_message_from(round_intake) || active_message
          current_bubble_has_text = false if round_intake.split
        end

        # Tag each result with its round (see .group_by_round), the turn that made it,
        # and any steering messages taken in after this round.
        round_tag = { round: iteration }
        round_tag[:assistant_content] = response.assistant_content if response.assistant_content
        round_tag[:steering_messages] = round_steering_texts if round_steering_texts.any?
        tagged_round_results = function_results.map { |result| result.merge(round_tag) }
        in_flight_function_results.concat(tagged_round_results)

        # After the final permitted round the follow-up request forbids further
        # tool calls via tool_choice, so the model answers in words with what it
        # has. The real tool definitions stay in the request: Anthropic rejects
        # messages containing tool blocks when no tools are defined.
        final_round = iteration == max_tool_call_iterations

        response, response_has_text = request_response(
          prompt: current_prompt,
          function_results: provider_preserves_response_context? ? tagged_round_results : in_flight_function_results.dup,
          previous_response_id: response.id,
          tool_choice: final_round ? :none : nil,
          follows_text: current_bubble_has_text
        )
        current_bubble_has_text ||= response_has_text
      end

      raise EmptyResponseError, "Assistant returned neither text nor tool calls" unless current_bubble_has_text

      emit(:response, { id: response.id })

      # Atomically check for steering messages arrived during the final answer
      # before finishing; continue this same reply if any are waiting.
      final_intake = consume_steering(finish_if_empty: true)
      if final_intake.nil? || final_intake.finished
        finished_under_lock = true if final_intake&.finished
        break
      end

      continuation_texts = steering_texts_from(final_intake)
      break if continuation_texts.empty?

      active_message = latest_steering_message_from(final_intake) || active_message
      current_prompt = continuation_texts.first
      pending_steering_texts = continuation_texts.drop(1)
      current_previous_response_id = response.id
      reset_history_cache!
    end

    finished_under_lock
  end

  private
    attr_reader :message, :model, :instructions, :function_tool_caller, :llm, :reply, :take_steering_messages

    PARAGRAPH_BREAK = "\n\n"

    ROUNDS_LEFT_NOTE = "No tool rounds left: answer now in words with what you have, and say what you did not get to."

    # Tells the model its rounds left after each round, on the round's last result: a tool result is
    # the one place every provider sends after the history, so the prompt and history stay a stable
    # prefix for caching. The first request's budget is in the prompt's session context.
    def with_rounds_left(results, rounds_left)
      note = { tool_rounds_left: rounds_left }
      note[:note] = ROUNDS_LEFT_NOTE if rounds_left.zero?

      *earlier, last = results
      output = last[:output]
      tagged = output.is_a?(Hash) ? output.merge(note) : { result: output, **note }
      [ *earlier, last.merge(output: tagged) ]
    end

    # Extracts the newest single-line readable point from streamed provider thinking
    # summaries, stripping markdown formatting and throttling rapid token deltas so
    # status updates stay live without spamming DB writes or Turbo broadcasts.
    class ThinkingSummaryTracker
      THROTTLE_SECONDS = 0.5
      MIN_LIVE_CHARS = 12
      MIN_LIVE_WORDS = 2
      MAX_LINE_LENGTH = 160

      def initialize(throttle_seconds: THROTTLE_SECONDS, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
        @throttle_seconds = throttle_seconds
        @clock = clock
        @buffer = +""
        @last_emitted = nil
        @part_last_emitted_at = nil
      end

      def reset_part!
        @buffer = +""
        @part_last_emitted_at = nil
      end

      def push(delta)
        return nil if delta.to_s.empty?

        @buffer << delta
        completed_newline = delta.include?("\n")
        candidate = extract_newest_point
        return nil if candidate.blank? || candidate == @last_emitted

        now = @clock.call
        if @part_last_emitted_at.nil? || completed_newline || (now - @part_last_emitted_at) >= @throttle_seconds
          @last_emitted = candidate
          @part_last_emitted_at = now
          candidate
        end
      end

      private
        def extract_newest_point
          raw_lines = @buffer.split(/\r?\n/, -1)
          in_progress = clean_line(raw_lines.last)
          return in_progress if readable_live_point?(in_progress)

          raw_lines[0..-2].reverse_each do |raw|
            cleaned = clean_line(raw)
            return cleaned if cleaned.present?
          end

          nil
        end

        def readable_live_point?(line)
          line.length >= MIN_LIVE_CHARS && line.split.size >= MIN_LIVE_WORDS
        end

        def clean_line(raw)
          text = raw.to_s.strip
          loop do
            stripped = text.sub(/\A(?:>+\s*|#+\s+|[-*+]\s+|\d+[.)]\s+)/, "")
            break if stripped == text

            text = stripped
          end

          text = text.gsub(/\*\*(.+?)\*\*/, '\1')
          text = text.gsub(/__(.+?)__/, '\1')
          text = text.gsub(/`([^`]+)`/, '\1')
          text = text.gsub(/(?<!\w)\*([^*]+)\*(?!\w)/, '\1')
          text = text.gsub(/\*\*|__|`|(?:\A[\*_]+)|(?:[\*_]+\z)/, "")
          text = text.gsub(/\s+/, " ").strip
          return "" unless text.match?(/[[:alnum:]]/)

          text.truncate(MAX_LINE_LENGTH, separator: /\s/)
        end
    end

    # follows_text: an earlier round of this answer already streamed text. Each round's text is its own
    # paragraph, so this round's opens with a paragraph break rather than running on from the last word.
    def request_response(prompt: message.content, function_results: [], steering_messages: [], previous_response_id: nil, tool_choice: nil, follows_text: false)
      response_has_text = false
      leading_whitespace = +""
      summary_tracker = ThinkingSummaryTracker.new

      streamer = proc do |chunk|
        if chunk.type == "thinking_summary_part"
          summary_tracker.reset_part!
        elsif chunk.type == "thinking_summary"
          point = summary_tracker.push(chunk.data)
          emit(:progress, point) if point
        # A whitespace-only chunk is real text (OpenAI streams the space before a number as its own chunk),
        # but a message cannot be saved with whitespace-only content, so hold leading whitespace back
        # until the first non-blank chunk arrives and emit it together with that chunk.
        elsif chunk.type == "output_text" && !chunk.data.to_s.empty?
          if response_has_text
            emit(:output_text, chunk.data)
          elsif chunk.data.blank?
            leading_whitespace << chunk.data
          else
            response_has_text = true
            emit(:progress, I18n.t("chats.writing"))
            text = leading_whitespace + chunk.data
            text = PARAGRAPH_BREAK + text.lstrip if follows_text
            emit(:output_text, text)
            leading_whitespace = +""
          end
        end
      end

      response = get_llm_response(
        prompt: prompt,
        streamer: streamer,
        function_results: function_results,
        steering_messages: steering_messages,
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
      @max_tool_call_iterations ||= self.class.max_tool_call_iterations
    end

    def get_llm_response(prompt:, streamer:, function_results: [], steering_messages: [], previous_response_id: nil, tool_choice: nil)
      Usage.capture("ai_assistant_served_daily")
      # Built before the gate is held: compaction may make its own request through it.
      history = openai_messages_payload

      request_options = {
        model: model,
        instructions: instructions,
        functions: function_tool_caller.function_definitions,
        function_results: function_results,
        tool_choice: tool_choice,
        messages: history,
        streamer: streamer,
        previous_response_id: previous_response_id,
        session_id: chat_session_id,
        user_identifier: chat_user_identifier,
        family: message.chat&.user&.family,
        reasoning_effort: reasoning_effort,
        thinking_summary: true
      }
      request_options[:steering_messages] = steering_messages if steering_messages.present?

      response = Ai::Sequencer.hold_for_chat(chat_endpoint, user: chat&.user, reply:, on_place: on_request_place) do
        llm.chat_response(prompt, **request_options)
      end

      unless response.success?
        raise response.error
      end

      response.data
    end

    def consume_steering(finish_if_empty: false)
      return nil unless take_steering_messages

      intake = take_steering_messages.call(finish_if_empty: finish_if_empty)
      if intake&.assistant_message.respond_to?(:gate_id) && intake.assistant_message
        @reply = intake.assistant_message.gate_id
      end
      intake
    end

    def initial_prompt_and_steering
      return [ message.content, [] ] unless provider_preserves_response_context?

      unanswered = trailing_unanswered_user_messages
      if message.respond_to?(:id) && message.id.present? && unanswered.any? { |m| m.id == message.id }
        texts = unanswered.filter_map { |m| m.content.presence }
        return [ texts.first, texts.drop(1) ] if texts.any?
      end

      [ message.content, [] ]
    end

    def trailing_unanswered_user_messages
      last_assistant_index = complete_chat_messages.rindex { |chat_message| chat_message.role == "assistant" }
      candidates = last_assistant_index ? complete_chat_messages[(last_assistant_index + 1)..] : complete_chat_messages
      candidates.select { |chat_message| chat_message.role == "user" }
    end

    def latest_steering_message_from(intake)
      Array(intake&.taken_messages).reverse_each.find { |item| item.is_a?(UserMessage) }
    end

    def steering_texts_from(intake)
      Array(intake&.taken_messages).filter_map do |item|
        text = item.respond_to?(:content) ? item.content : item
        text.presence
      end
    end

    def reset_history_cache!
      remove_instance_variable(:@complete_chat_messages) if defined?(@complete_chat_messages)
      remove_instance_variable(:@openai_messages_payload) if defined?(@openai_messages_payload)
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

      @reasoning_effort =
        if Assistant::ModelPickerCatalog.effort_encoded?(model)
          nil
        else
          Assistant::TokenBudget.reasoning_effort
        end
    end

    def chat_endpoint
      return @chat_endpoint if defined?(@chat_endpoint)

      @chat_endpoint = Ai::Sequencer.chat_endpoint(chat&.user)
    end

    # Memoized so a chat turn fires one history query, however many requests it makes.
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

    # The OpenAI-shaped history (role: "user" | "assistant" | "tool"; tool_call_id pairing), fit to
    # the provider's history budget once per turn by Assistant::HistoryCompactor. Each provider puts
    # it in its endpoint's form. The Responses path chains history server-side, so is not compacted.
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
        # Tool calls have no association order; sort them so each replay of the history is the same
        # and the calls come in the order the model made them.
        tool_calls = chat_message.tool_calls.sort_by { |tc| [ tc.created_at || Time.zone.at(0), tc.id.to_s ] }
        if tool_calls.any?
          messages = [ {
            role: chat_message.role,
            content: chat_message.content || "",
            tool_calls: tool_calls.map(&:to_tool_call)
          } ]

          tool_calls.map(&:to_result).each do |fn_result|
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

    def on_request_place
      ->(waited) do
        emit(:request, waited)
        emit(:progress, I18n.t("chats.thinking"))
      end
    end

    # The summary is made by the chat's own provider and model, with no tools.
    def summarize(prompt, summary_instructions)
      response = Ai::Sequencer.hold_for_chat(chat_endpoint, user: chat&.user, reply:, on_place: on_request_place) do
        llm.chat_response(
          prompt,
          model: model,
          instructions: summary_instructions,
          session_id: chat_session_id,
          reasoning_effort: reasoning_effort,
          user_identifier: chat_user_identifier,
          family: chat&.user&.family
        )
      end
      raise response.error unless response.success?

      response.data.messages.map(&:output_text).join("\n")
    end
end
