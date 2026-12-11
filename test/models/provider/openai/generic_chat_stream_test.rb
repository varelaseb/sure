# frozen_string_literal: true

require "socket"
require "test_helper"

class Provider::Openai::GenericChatStreamTest < ActiveSupport::TestCase
  setup do
    @provider = Provider::Openai.new(
      "test-token",
      uri_base: "https://gateway.example.com/v1",
      model: "gemini-4-neon-high"
    )
    @family = families(:dylan_family)
  end

  test "streams delta.content chunks live and records final ChatResponse and LlmUsage" do
    usage = { "prompt_tokens" => 40, "completion_tokens" => 12, "total_tokens" => 52 }
    captured_params = nil

    @provider.send(:client).expects(:chat).with do |parameters:|
      captured_params = parameters
      stream = parameters[:stream]
      assert stream.respond_to?(:call)
      assert_equal({ include_usage: true }, parameters[:stream_options])

      stream.call({ "id" => "chatcmpl-stream-1", "model" => "gemini-4-neon-high", "choices" => [ { "index" => 0, "delta" => { "role" => "assistant", "content" => "" } } ] })
      stream.call({ "id" => "chatcmpl-stream-1", "model" => "gemini-4-neon-high", "choices" => [ { "index" => 0, "delta" => { "content" => "Total" } } ] })
      stream.call({ "id" => "chatcmpl-stream-1", "model" => "gemini-4-neon-high", "choices" => [ { "index" => 0, "delta" => { "content" => " " } } ] })
      stream.call({ "id" => "chatcmpl-stream-1", "model" => "gemini-4-neon-high", "choices" => [ { "index" => 0, "delta" => { "content" => "$1,250" } } ] })
      stream.call({ "id" => "chatcmpl-stream-1", "model" => "gemini-4-neon-high", "choices" => [], "usage" => usage })
      true
    end.returns("")

    collected = []
    response = nil
    assert_difference -> { @family.llm_usages.count }, 1 do
      response = @provider.chat_response(
        "What is my balance?",
        model: "gemini-4-neon-high",
        family: @family,
        streamer: ->(chunk) { collected << chunk }
      )
    end

    assert response.success?
    assert_equal "chatcmpl-stream-1", response.data.id
    assert_equal "gemini-4-neon-high", response.data.model
    assert_equal [ "Total $1,250" ], response.data.messages.map(&:output_text)
    assert_empty response.data.function_requests

    assert_equal [
      [ "output_text", "Total" ],
      [ "output_text", " " ],
      [ "output_text", "$1,250" ]
    ], collected.reject { |c| c.type == "response" }.map { |c| [ c.type, c.data ] }

    response_chunk = collected.find { |c| c.type == "response" }
    assert_equal response.data, response_chunk.data
    assert_equal usage, response_chunk.usage

    recorded = @family.llm_usages.order(:created_at).last
    assert_equal [ 40, 12, 52 ], [ recorded.prompt_tokens, recorded.completion_tokens, recorded.total_tokens ]
    assert_equal "succeeded", recorded.status
  end

  test "streams delta.reasoning_content as thinking_summary_part then thinking_summary without leaking into messages" do
    @provider.send(:client).expects(:chat).with do |parameters:|
      stream = parameters[:stream]
      stream.call({ "id" => "chatcmpl-think", "model" => "gemini-4-neon-high", "choices" => [ { "delta" => { "reasoning_content" => "Checking " } } ] })
      stream.call({ "id" => "chatcmpl-think", "model" => "gemini-4-neon-high", "choices" => [ { "delta" => { "reasoning_content" => "checking accounts\n" } } ] })
      stream.call({ "id" => "chatcmpl-think", "model" => "gemini-4-neon-high", "choices" => [ { "delta" => { "reasoning_content" => "" } } ] })
      stream.call({ "id" => "chatcmpl-think", "model" => "gemini-4-neon-high", "choices" => [ { "delta" => { "reasoning" => "Comparing balances" } } ] })
      stream.call({ "id" => "chatcmpl-think", "model" => "gemini-4-neon-high", "choices" => [ { "delta" => { "content" => "You have $500." } } ] })
      true
    end.returns(nil)

    collected = []
    response = @provider.chat_response(
      "How much cash do I have?",
      model: "gemini-4-neon-high",
      thinking_summary: true,
      streamer: ->(chunk) { collected << chunk }
    )

    assert response.success?
    assert_equal [
      [ "thinking_summary_part", nil ],
      [ "thinking_summary", "Checking " ],
      [ "thinking_summary", "checking accounts\n" ],
      [ "thinking_summary", "Comparing balances" ],
      [ "output_text", "You have $500." ]
    ], collected.reject { |c| c.type == "response" }.map { |c| [ c.type, c.data ] }
    assert_equal [ "You have $500." ], response.data.messages.map(&:output_text)
  end

  test "accumulates fragmented tool_calls across chunks and indices while preserving extra_content" do
    extra_one = { "google" => { "thought_signature" => "sig_stream_1" } }
    extra_two = { "google" => { "thought_signature" => "sig_stream_2" } }

    @provider.send(:client).expects(:chat).with do |parameters:|
      stream = parameters[:stream]
      stream.call({
        "id" => "chatcmpl-tools",
        "model" => "gemini-4-neon-high",
        "choices" => [ {
          "delta" => {
            "tool_calls" => [
              {
                "index" => 1,
                "id" => "call_second",
                "type" => "function",
                "function" => { "name" => "get_bills", "arguments" => '{"status":' }
              }
            ]
          }
        } ]
      })
      stream.call({
        "id" => "chatcmpl-tools",
        "model" => "gemini-4-neon-high",
        "choices" => [ {
          "delta" => {
            "tool_calls" => [
              {
                "index" => 0,
                "id" => "call_first",
                "type" => "function",
                "function" => { "name" => "get_accounts", "arguments" => '{"include_' },
                "extra_content" => extra_one
              }
            ]
          }
        } ]
      })
      stream.call({
        "id" => "chatcmpl-tools",
        "model" => "gemini-4-neon-high",
        "choices" => [ {
          "delta" => {
            "tool_calls" => [
              { "index" => 0, "function" => { "arguments" => 'disabled":false}' } },
              { "index" => 1, "function" => { "arguments" => '"upcoming"}' }, "extra_content" => extra_two }
            ]
          }
        } ]
      })
      true
    end.returns(nil)

    collected = []
    response = @provider.chat_response(
      "Check my accounts and upcoming bills",
      model: "gemini-4-neon-high",
      streamer: ->(chunk) { collected << chunk }
    )

    assert response.success?
    assert_empty response.data.messages
    assert_equal 2, response.data.function_requests.size

    first, second = response.data.function_requests
    assert_equal "call_first", first.id
    assert_equal "call_first", first.call_id
    assert_equal "get_accounts", first.function_name
    assert_equal '{"include_disabled":false}', first.function_args
    assert_equal extra_one, first.extra_content

    assert_equal "call_second", second.id
    assert_equal "call_second", second.call_id
    assert_equal "get_bills", second.function_name
    assert_equal '{"status":"upcoming"}', second.function_args
    assert_equal extra_two, second.extra_content

    assert_equal [ "response" ], collected.map(&:type)
  end

  test "streams SSE responses over real HTTP including reasoning_content, text, and LlmUsage" do
    usage = { "prompt_tokens" => 24, "completion_tokens" => 9, "total_tokens" => 33 }
    sse_frames = [
      "data: #{{ id: 'chatcmpl-http-sse', model: 'gemini-4-neon-high', choices: [ { delta: { reasoning_content: 'Reading balances' } } ] }.to_json}\n\n",
      "data: #{{ id: 'chatcmpl-http-sse', model: 'gemini-4-neon-high', choices: [ { delta: { content: 'Total is ' } } ] }.to_json}\n\n",
      "data: #{{ id: 'chatcmpl-http-sse', model: 'gemini-4-neon-high', choices: [ { delta: { content: '€42.' } } ] }.to_json}\n\n",
      "data: #{{ id: 'chatcmpl-http-sse', model: 'gemini-4-neon-high', choices: [], usage: usage }.to_json}\n\n",
      "data: [DONE]\n\n"
    ]

    with_http_gateway(content_type: "text/event-stream", body_chunks: sse_frames) do |base_url, captured|
      provider = Provider::Openai.new("test-token", uri_base: base_url, model: "gemini-4-neon-high")
      collected = []
      response = nil

      assert_difference -> { @family.llm_usages.count }, 1 do
        response = provider.chat_response(
          "What is my balance?",
          model: "gemini-4-neon-high",
          family: @family,
          reasoning_effort: "medium",
          streamer: ->(chunk) { collected << chunk }
        )
      end

      assert response.success?, response.error&.message
      assert_equal "chatcmpl-http-sse", response.data.id
      assert_equal [ "Total is €42." ], response.data.messages.map(&:output_text)

      sent_body = JSON.parse(captured.first[:body])
      assert_equal true, sent_body["stream"]
      assert_equal({ "include_usage" => true }, sent_body["stream_options"])
      assert_not sent_body.key?("reasoning_effort")

      assert_equal [
        [ "thinking_summary_part", nil ],
        [ "thinking_summary", "Reading balances" ],
        [ "output_text", "Total is " ],
        [ "output_text", "€42." ]
      ], collected.reject { |c| c.type == "response" }.map { |c| [ c.type, c.data ] }
      assert_equal usage, collected.last.usage

      recorded = @family.llm_usages.order(:created_at).last
      assert_equal [ 24, 9, 33 ], [ recorded.prompt_tokens, recorded.completion_tokens, recorded.total_tokens ]
      assert_equal "succeeded", recorded.status
    end
  end

  test "falls back cleanly over real HTTP when a streaming request returns 200 application/json" do
    usage = { "prompt_tokens" => 15, "completion_tokens" => 8, "total_tokens" => 23 }
    payload = {
      "id" => "chatcmpl-sync-fallback",
      "model" => "gemini-4-neon-high",
      "choices" => [ {
        "message" => {
          "role" => "assistant",
          "reasoning_content" => "Checking account list",
          "content" => "All set — €100."
        }
      } ],
      "usage" => usage
    }.to_json
    # Split across multiple writes (including mid-UTF-8 byte sequence) to prove raw-byte buffering.
    split_at = payload.bytes.each_index.find { |i| payload.bytes[i] >= 0x80 } + 1
    body_chunks = [ payload.byteslice(0, split_at), payload.byteslice(split_at..) ]

    with_http_gateway(content_type: "application/json; charset=utf-8", body_chunks: body_chunks) do |base_url, captured|
      provider = Provider::Openai.new("test-token", uri_base: base_url, model: "gemini-4-neon-high")
      collected = []
      response = nil

      assert_difference -> { @family.llm_usages.count }, 1 do
        response = provider.chat_response(
          "Hello",
          model: "gemini-4-neon-high",
          family: @family,
          streamer: ->(chunk) { collected << chunk }
        )
      end

      assert response.success?, response.error&.message
      assert_equal "chatcmpl-sync-fallback", response.data.id
      assert_equal [ "All set — €100." ], response.data.messages.map(&:output_text)

      sent_body = JSON.parse(captured.first[:body])
      assert_equal true, sent_body["stream"]
      assert_equal({ "include_usage" => true }, sent_body["stream_options"])

      assert_equal [
        [ "thinking_summary_part", nil ],
        [ "thinking_summary", "Checking account list" ],
        [ "output_text", "All set — €100." ]
      ], collected.reject { |c| c.type == "response" }.map { |c| [ c.type, c.data ] }
      assert_equal usage, collected.last.usage

      recorded = @family.llm_usages.order(:created_at).last
      assert_equal [ 15, 8, 23 ], [ recorded.prompt_tokens, recorded.completion_tokens, recorded.total_tokens ]
      assert_equal "succeeded", recorded.status
    end
  end

  test "omits stream and stream_options when streamer is nil" do
    captured_params = nil
    @provider.send(:client).expects(:chat).with do |parameters:|
      captured_params = parameters
      true
    end.returns({
      "id" => "chatcmpl-sync",
      "model" => "gemini-4-neon",
      "choices" => [ { "message" => { "role" => "assistant", "content" => "Done" } } ]
    })

    response = @provider.chat_response("Hi", model: "gemini-4-neon")

    assert response.success?
    assert_not captured_params.key?(:stream)
    assert_not captured_params.key?(:stream_options)
  end

  test "omits reasoning_effort when model identifier encodes effort suffix and sends it otherwise" do
    sent_by_model = {}
    @provider.send(:client).stubs(:chat).with do |parameters:|
      sent_by_model[parameters[:model]] = parameters
      true
    end.returns({
      "id" => "chatcmpl-effort",
      "model" => "m",
      "choices" => [ { "message" => { "role" => "assistant", "content" => "ok" } } ]
    })

    %w[
      gemini-4-neon-low
      gemini-4-neon-medium
      gemini-4-neon-high
      gemini-4-neon-xhigh
      gemini-4-carbon-XHIGH
    ].each do |tiered_model|
      response = @provider.chat_response("Hi", model: tiered_model, reasoning_effort: "medium")
      assert response.success?, tiered_model
      assert_not sent_by_model[tiered_model].key?(:reasoning_effort), "expected no reasoning_effort for #{tiered_model}"
    end

    %w[gpt-4.1 gemini-4-neon claude-opus-5-5].each do |plain_model|
      response = @provider.chat_response("Hi", model: plain_model, reasoning_effort: "medium")
      assert response.success?, plain_model
      assert_equal "medium", sent_by_model[plain_model][:reasoning_effort], plain_model
    end
  end

  test "mid-stream exception surfaces as Provider::Openai::Error and records failed LlmUsage" do
    @provider.send(:client).expects(:chat).with do |parameters:|
      parameters[:stream].call({
        "id" => "chatcmpl-drop",
        "model" => "gemini-4-neon-high",
        "choices" => [ { "delta" => { "content" => "Partial" } } ]
      })
      true
    end.raises(Faraday::TimeoutError, "execution expired")

    collected = []
    response = nil
    assert_difference -> { @family.llm_usages.count }, 1 do
      response = @provider.chat_response(
        "Hello",
        model: "gemini-4-neon-high",
        family: @family,
        streamer: ->(chunk) { collected << chunk }
      )
    end

    assert_not response.success?
    assert_kind_of Provider::Openai::Error, response.error
    assert_match(/execution expired/, response.error.message)
    assert_equal [ [ "output_text", "Partial" ] ], collected.map { |c| [ c.type, c.data ] }

    recorded = @family.llm_usages.order(:created_at).last
    assert_equal "failed", recorded.status
    assert_equal 0, recorded.total_tokens
    assert_match(/execution expired/, recorded.metadata["error"])
  end

  test "mid-stream error chunk records error and preserves reported usage" do
    partial_usage = { "prompt_tokens" => 30, "completion_tokens" => 10, "total_tokens" => 40 }

    @provider.send(:client).expects(:chat).with do |parameters:|
      stream = parameters[:stream]
      stream.call({
        "id" => "chatcmpl-err",
        "model" => "gemini-4-neon-high",
        "choices" => [ { "delta" => { "content" => "Starting" } } ]
      })
      stream.call({
        "error" => { "message" => "Rate limit exceeded", "code" => "429" },
        "usage" => partial_usage
      })
      true
    end.returns("")

    response = nil
    assert_difference -> { @family.llm_usages.count }, 1 do
      response = @provider.chat_response(
        "Hello",
        model: "gemini-4-neon-high",
        family: @family,
        streamer: ->(_) { }
      )
    end

    assert_not response.success?
    assert_kind_of Provider::Openai::Error, response.error
    assert_match(/Rate limit exceeded/, response.error.message)
    assert_match(/429/, response.error.message)

    recorded = @family.llm_usages.order(:created_at).last
    assert_equal "failed", recorded.status
    assert_equal [ 30, 10, 40 ], [ recorded.prompt_tokens, recorded.completion_tokens, recorded.total_tokens ]
    assert_equal 429, recorded.metadata["http_status_code"]
  end

  test "empty stream with no chunks and non-Hash return fails cleanly and records failed LlmUsage" do
    @provider.send(:client).expects(:chat).returns("")

    response = nil
    assert_difference -> { @family.llm_usages.count }, 1 do
      response = @provider.chat_response(
        "Hello",
        model: "gemini-4-neon-high",
        family: @family,
        streamer: ->(_) { }
      )
    end

    assert_not response.success?
    assert_kind_of Provider::Openai::Error, response.error
    assert_match(/ended without any response chunks/i, response.error.message)

    recorded = @family.llm_usages.order(:created_at).last
    assert_equal "failed", recorded.status
  end

  test "ruby-openai serializes stream: true and feeds SSE data frames into generic_chat_response" do
    client = @provider.send(:client)
    sse_payload = [
      "data: #{{ id: 'chatcmpl-sse', model: 'gemini-4-neon-high', choices: [ { delta: { reasoning_content: 'Reading balances' } } ] }.to_json}\n\n",
      "data: #{{ id: 'chatcmpl-sse', model: 'gemini-4-neon-high', choices: [ { delta: { content: 'Done.' } } ] }.to_json}\n\n",
      "data: #{{ id: 'chatcmpl-sse', model: 'gemini-4-neon-high', choices: [], usage: { prompt_tokens: 5, completion_tokens: 2, total_tokens: 7 } }.to_json}\n\n",
      "data: [DONE]\n\n"
    ].join

    fake_req = Struct.new(:headers, :body, :options, :params).new({}, nil, Struct.new(:on_data).new(nil), {})
    sent_body = nil

    client.expects(:chat).with do |parameters:|
      client.send(:configure_json_post_request, fake_req, parameters)
      sent_body = JSON.parse(fake_req.body)
      env = Struct.new(:status).new(200)
      fake_req.options.on_data.call(sse_payload, sse_payload.bytesize, env)
      true
    end.returns("")

    collected = []
    response = @provider.chat_response(
      "Hi",
      model: "gemini-4-neon-high",
      reasoning_effort: "medium",
      streamer: ->(chunk) { collected << chunk }
    )

    assert response.success?
    assert_equal true, sent_body["stream"]
    assert_equal({ "include_usage" => true }, sent_body["stream_options"])
    assert_not sent_body.key?("reasoning_effort")
    assert_equal [
      [ "thinking_summary_part", nil ],
      [ "thinking_summary", "Reading balances" ],
      [ "output_text", "Done." ]
    ], collected.reject { |c| c.type == "response" }.map { |c| [ c.type, c.data ] }
    assert_equal [ "Done." ], response.data.messages.map(&:output_text)
  end

  test "accumulator handles tool calls without index and resets thinking part after text" do
    accumulator = Provider::Openai::GenericChatStreamAccumulator.new(default_model: "gemini-4-neon-high")

    chunks = []
    chunks.concat(accumulator.consume({ "choices" => [ { "delta" => { "reasoning_content" => "First thought" } } ] }))
    chunks.concat(accumulator.consume({ "choices" => [ { "delta" => { "content" => "Hello" } } ] }))
    chunks.concat(accumulator.consume({ "choices" => [ { "delta" => { "reasoning_content" => "Second thought" } } ] }))
    chunks.concat(accumulator.consume({
      "choices" => [ {
        "delta" => {
          "tool_calls" => [
            { "id" => "call_a", "function" => { "name" => "get_accounts", "arguments" => '{"a":' } }
          ]
        }
      } ]
    }))
    chunks.concat(accumulator.consume({
      "choices" => [ {
        "delta" => {
          "tool_calls" => [
            { "function" => { "arguments" => "1}" } }
          ]
        }
      } ]
    }))

    assert_equal [
      [ "thinking_summary_part", nil ],
      [ "thinking_summary", "First thought" ],
      [ "output_text", "Hello" ],
      [ "thinking_summary_part", nil ],
      [ "thinking_summary", "Second thought" ]
    ], chunks.map { |c| [ c.type, c.data ] }

    response = accumulator.to_response
    assert_equal "gemini-4-neon-high", response.model
    assert_equal 1, response.function_requests.size
    assert_equal "call_a", response.function_requests.first.call_id
    assert_equal '{"a":1}', response.function_requests.first.function_args
  end

  test "streams thinking summaries, fragmented tool calls with thought signatures, and words through Assistant::Responder" do
    echo_fn = Class.new(Assistant::Function) do
      def self.name = "get_balance"
      def self.description = "Gets an account balance"
      def progress_label(_params = {}) = "Checking your balance"
      def call(params = {}) = { account: params["account"], balance: 2500 }
    end

    chat = chats(:two)
    message = chat.messages.create!(type: "UserMessage", content: "What is my checking balance?", ai_model: "gemini-4-neon-high")
    extra = { "google" => { "thought_signature" => "sig_round_1_token" } }
    sent_requests = []

    @provider.send(:client).stubs(:chat).with do |parameters:|
      sent_requests << parameters
      stream = parameters[:stream]
      if sent_requests.size == 1
        stream.call({ "id" => "chatcmpl-r1", "model" => "gemini-4-neon-high", "choices" => [ { "delta" => { "reasoning_content" => "Looking up checking account balance\n" } } ] })
        stream.call({
          "id" => "chatcmpl-r1",
          "model" => "gemini-4-neon-high",
          "choices" => [ {
            "delta" => {
              "tool_calls" => [ {
                "index" => 0,
                "id" => "call_bal_1",
                "type" => "function",
                "function" => { "name" => "get_balance", "arguments" => '{"account":' },
                "extra_content" => extra
              } ]
            }
          } ]
        })
        stream.call({
          "id" => "chatcmpl-r1",
          "model" => "gemini-4-neon-high",
          "choices" => [ {
            "delta" => {
              "tool_calls" => [ { "index" => 0, "function" => { "arguments" => '"Checking"}' } } ]
            }
          } ]
        })
      else
        stream.call({ "id" => "chatcmpl-r2", "model" => "gemini-4-neon-high", "choices" => [ { "delta" => { "reasoning_content" => "Summarizing the checking balance\n" } } ] })
        stream.call({ "id" => "chatcmpl-r2", "model" => "gemini-4-neon-high", "choices" => [ { "delta" => { "content" => "Your Checking " } } ] })
        stream.call({ "id" => "chatcmpl-r2", "model" => "gemini-4-neon-high", "choices" => [ { "delta" => { "content" => "balance is $2,500." } } ] })
      end
      true
    end.returns("")

    responder = Assistant::Responder.new(
      message: message,
      model: "gemini-4-neon-high",
      instructions: "Help the user.",
      function_tool_caller: Assistant::FunctionToolCaller.new([ echo_fn.new(nil) ]),
      llm: @provider
    )

    progress_events = []
    streamed_text = []
    responder.on(:progress) { |label| progress_events << label }
    responder.on(:output_text) { |text| streamed_text << text }

    with_env_overrides("LLM_REASONING_EFFORT" => "medium") do
      responder.respond
    end

    assert_equal 2, sent_requests.size
    assert sent_requests.none? { |req| req.key?(:reasoning_effort) }

    replayed_tool_call = sent_requests.second[:messages].find { |m| m[:role] == "assistant" }[:tool_calls].first
    assert_equal extra, replayed_tool_call[:extra_content]

    assert_includes progress_events, "Looking up checking account balance"
    assert_includes progress_events, "Checking your balance"
    assert_includes progress_events, "Summarizing the checking balance"
    assert_includes progress_events, I18n.t("chats.writing")
    assert_equal "Your Checking balance is $2,500.", streamed_text.join
  end

  private
    def with_http_gateway(content_type:, body_chunks:, status: "200 OK")
      server = TCPServer.new("127.0.0.1", 0)
      port = server.addr[1]
      captured = []

      thread = Thread.new do
        socket = server.accept
        request_line = socket.gets.to_s
        headers = {}
        while (line = socket.gets) && line != "\r\n"
          key, value = line.split(":", 2)
          headers[key.downcase] = value.to_s.strip if key
        end
        content_length = headers["content-length"].to_i
        body = content_length.positive? ? socket.read(content_length) : ""
        captured << { request_line: request_line, headers: headers, body: body }

        full_bytes = body_chunks.sum(&:bytesize)
        socket.write("HTTP/1.1 #{status}\r\n")
        socket.write("Content-Type: #{content_type}\r\n")
        socket.write("Content-Length: #{full_bytes}\r\n")
        socket.write("Connection: close\r\n\r\n")
        body_chunks.each do |chunk|
          socket.write(chunk)
          socket.flush
        end
        socket.close
      rescue IOError, SystemCallError
        nil
      end

      yield "http://127.0.0.1:#{port}/v1", captured
    ensure
      server&.close
      thread&.join(2)
    end
end
