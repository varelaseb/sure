class Assistant::Builtin < Assistant::Base
  include Assistant::Provided
  include Assistant::Configurable

  attr_reader :instructions

  class << self
    def for_chat(chat)
      config = config_for(chat)
      new(chat, instructions: config[:instructions], functions: config[:functions])
    end
  end

  def initialize(chat, instructions: nil, functions: [])
    super(chat)
    @instructions = instructions
    @functions = functions
  end

  def respond_to(message, assistant_message: nil)
    # Use the thread's picked model when a configured provider supports it;
    # otherwise fall back to the instance's current default chat model.
    model, llm_provider = resolve_model_and_provider
    assistant_message ||= AssistantMessage.new(chat: chat, content: "", ai_model: model, status: :pending)
    assistant_message.update_columns(ai_model: model) if assistant_message.persisted? && assistant_message.ai_model != model

    unless llm_provider
      raise StandardError, build_no_provider_error_message(model)
    end

    take_steering_messages = ->(finish_if_empty: false) do
      intake = chat.take_steering_messages!(
        assistant_message,
        model: model,
        finish_if_empty: finish_if_empty
      )
      return nil unless intake

      assistant_message = intake.assistant_message if intake.assistant_message
      intake
    end

    responder = Assistant::Responder.new(
      message: message,
      model: model,
      instructions: instructions,
      function_tool_caller: function_tool_caller,
      llm: llm_provider,
      reply: assistant_message.gate_id,
      take_steering_messages: take_steering_messages
    )

    responder.on(:request) do |waited|
      assistant_message.waited!(waited) if assistant_message.pending?
    end

    responder.on(:progress) do |label|
      assistant_message.report_progress!(label)
    end

    responder.on(:output_text) do |text|
      assistant_message.stream_text!(text)
    end

    responder.on(:response) do |data|
      if data[:function_tool_calls].present?
        assistant_message.tool_calls.concat(data[:function_tool_calls])
      else
        chat.update_latest_response!(data[:id])
      end
    end

    finished_under_lock = responder.respond(previous_response_id: chat.latest_assistant_response_id)
    assistant_message.finish! unless finished_under_lock
  rescue => e
    if assistant_message&.persisted?
      if assistant_message.content.blank?
        assistant_message.destroy
      else
        # Demote partially-streamed turns to `failed` and clear progress so history
        # builders exclude them and open clients drop the status line.
        assistant_message.fail!
      end
    end
    chat.promote_queued_steering_messages!
    chat.add_error(e)
  end

  private

    attr_reader :functions

    def resolve_model_and_provider
      picked = chat.ai_model.presence
      if picked && (picked_provider = get_model_provider(picked))
        return [ picked, picked_provider ]
      end

      fallback = Chat.default_model
      [ fallback, get_model_provider(fallback) ]
    end

    def function_tool_caller
      @function_tool_caller ||= Assistant::FunctionToolCaller.new(
        functions.map { |fn| fn.new(chat.user, chat: chat) }
      )
    end

    def build_no_provider_error_message(requested_model)
      available_providers = registry.providers
      if available_providers.empty?
        "No LLM provider configured that supports model '#{requested_model}'. " \
          "Please configure an LLM provider (e.g., OpenAI) in settings."
      else
        provider_details = available_providers.map do |provider|
          "  - #{provider.provider_name}: #{provider.supported_models_description}"
        end.join("\n")
        "No LLM provider configured that supports model '#{requested_model}'.\n\n" \
          "Available providers:\n#{provider_details}\n\n" \
          "Please either:\n" \
          "  1. Use a supported model from the list above, or\n" \
          "  2. Configure a provider that supports '#{requested_model}' in settings."
      end
    end
end
