class Provider::Openai::ChatConfig
  def initialize(functions: [], function_results: [], steering_messages: [])
    @functions = functions
    @function_results = function_results
    @steering_messages = Array(steering_messages).select(&:present?)
  end

  def tools
    functions.map do |fn|
      {
        type: "function",
        name: fn[:name],
        description: fn[:description],
        parameters: fn[:params_schema],
        strict: fn[:strict]
      }
    end
  end

  def build_input(prompt: nil)
    if function_results.any?
      items = []
      Assistant::Responder.group_by_round(function_results).each do |round_results|
        round_results.each do |fn_result|
          items << build_function_call_output(fn_result)
        end

        Array(round_results.first[:steering_messages]).each do |text|
          items << { role: "user", content: text } if text.present?
        end
      end

      steering_messages.each do |text|
        items << { role: "user", content: text }
      end
      items
    else
      items = prompt.present? ? [ { role: "user", content: prompt } ] : []
      steering_messages.each do |text|
        items << { role: "user", content: text }
      end
      items
    end
  end

  private
    attr_reader :functions, :function_results, :steering_messages

    def build_function_call_output(fn_result)
      # Handle nil explicitly to avoid serializing to "null"
      output = fn_result[:output]
      serialized_output = if output.nil?
        ""
      elsif output.is_a?(String)
        output
      else
        output.to_json
      end

      {
        type: "function_call_output",
        call_id: fn_result[:call_id],
        output: serialized_output
      }
    end
end
