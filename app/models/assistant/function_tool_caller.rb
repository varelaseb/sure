class Assistant::FunctionToolCaller
  Error = Class.new(StandardError)
  FunctionExecutionError = Class.new(Error)

  attr_reader :functions

  def initialize(functions = [])
    @functions = functions
  end

  # message: the chat message that asked, named on each change line the call logs.
  # on_step: optional callback invoked with a plain-words label before each tool runs.
  def fulfill_requests(function_requests, message: nil, on_step: nil)
    function_requests.map do |function_request|
      report_step(function_request, on_step) if on_step
      result = execute(function_request, message)

      ToolCall::Function.from_function_request(function_request, result)
    end
  end

  def function_definitions
    functions.map(&:to_definition)
  end

  private
    # Tool failures come back as data instead of raising, so one bad call no
    # longer aborts the whole turn. The hint steers the model toward a single
    # corrected retry (the system prompt pairs it with a retry-once rule).
    def execute(function_request, message)
      fn = find_function(function_request)

      if fn.nil?
        return {
          error: "Unknown tool: #{function_request.function_name}",
          hint: "Only call tools from the provided list."
        }
      end

      fn_args = JSON.parse(function_request.function_args.presence || "{}")
      return fn.call(fn_args) if fn.class.changes_data == false

      Assistant::ChangeLog.record(message: message, tool: fn.name) { fn.call(fn_args) }
    rescue JSON::ParserError => e
      Rails.logger.warn("Assistant tool #{function_request.function_name} got invalid JSON arguments: #{e.class}: #{e.message}")

      {
        error: "Arguments were not valid JSON",
        hint: "Re-send #{function_request.function_name} with valid JSON arguments."
      }
    rescue ActiveRecord::RecordNotFound => e
      Rails.logger.warn("Assistant tool #{function_request.function_name} raised #{e.class}: #{e.message}")

      # The raised message carries the scoped relation's full SQL, so returning
      # it verbatim handed any caller the access-control schema: the tables, the
      # owner/share join, the lot. MCP passes this straight through to an
      # external client, which needs only a guessed UUID to read it. The message
      # says nothing the caller can act on that the hint does not, and a
      # not-found is deliberately indistinguishable from a forbidden id.
      {
        error: "No such record, or it is not one you have access to",
        hint: "That record was not found. List valid options first (for example get_accounts or get_categories) and retry once with an exact match."
      }
    rescue Date::Error, ArgumentError, KeyError => e
      Rails.logger.warn("Assistant tool #{function_request.function_name} raised #{e.class}: #{e.message}")

      {
        error: e.message,
        hint: "Check argument formats (dates are YYYY-MM-DD) and retry once with corrected arguments."
      }
    rescue => e
      Rails.logger.error("Assistant tool #{fn.name} failed: #{e.class}: #{e.message}")

      {
        error: "#{fn.name} failed unexpectedly",
        hint: "Do not retry with the same arguments. Answer with the data you already have and note the gap."
      }
    end

    def find_function(function_request)
      functions.find { |f| f.name == function_request.function_name }
    end

    def report_step(function_request, on_step)
      label = resolve_progress_label(function_request)
      on_step.call(label)
    rescue => e
      Rails.logger.warn("Assistant tool #{function_request.function_name} progress callback failed: #{e.class}: #{e.message}")
    end

    def resolve_progress_label(function_request)
      fn = find_function(function_request)
      fn_args = parse_progress_args(function_request.function_args)
      fn&.progress_label(fn_args).presence || I18n.t("chats.working")
    rescue => e
      Rails.logger.warn("Assistant tool #{function_request.function_name} progress_label failed: #{e.class}: #{e.message}")
      I18n.t("chats.working")
    end

    def parse_progress_args(raw_args)
      parsed = JSON.parse(raw_args.presence || "{}")
      parsed.is_a?(Hash) ? parsed : {}
    rescue JSON::ParserError, TypeError
      {}
    end
end
