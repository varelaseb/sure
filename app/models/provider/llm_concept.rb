module Provider::LlmConcept
  extend ActiveSupport::Concern

  ChatMessage = Data.define(:id, :output_text)
  ChatStreamChunk = Data.define(:type, :data, :usage)
  # assistant_content: the reply as the provider's own assistant turn, for a provider that must send
  # a tool round's turn back as it came (Anthropic's thinking blocks); nil for any other.
  ChatResponse = Data.define(:id, :model, :messages, :function_requests, :assistant_content) do
    def initialize(id:, model:, messages:, function_requests:, assistant_content: nil)
      super
    end
  end
  ChatFunctionRequest = Data.define(:id, :call_id, :function_name, :function_args, :extra_content) do
    def initialize(id:, call_id:, function_name:, function_args:, extra_content: nil)
      super
    end
  end

  def chat_response(
    prompt,
    model:,
    instructions: nil,
    functions: [],
    function_results: [],
    steering_messages: [],
    tool_choice: nil,
    messages: nil,
    streamer: nil,
    previous_response_id: nil,
    session_id: nil,
    user_identifier: nil,
    reasoning_effort: nil,
    thinking_summary: false
  )
    raise NotImplementedError, "Subclasses must implement #chat_response"
  end
end
