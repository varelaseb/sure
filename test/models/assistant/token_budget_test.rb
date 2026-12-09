require "test_helper"

class Assistant::TokenBudgetTest < ActiveSupport::TestCase
  setup do
    Setting.stubs(:llm_context_window).returns(nil)
    Setting.stubs(:llm_reasoning_effort).returns(nil)
  end

  test "an unset window is 2,048 for an endpoint on the box or its local network" do
    with_env_overrides("LLM_CONTEXT_WINDOW" => nil) do
      %w[
        http://localhost:11434/v1 http://127.0.0.1:8080/v1 http://[::1]:8080/v1 http://10.0.0.5/v1
        http://172.20.1.2:8080 http://192.168.1.20:11434/v1 http://[fd00::5]/v1 http://ollama:11434/v1
      ].each { |url| assert_equal 2048, Assistant::TokenBudget.context_window(url), url }
    end
  end

  test "an unset window is 128,000 for any other endpoint, OpenAI's own included" do
    with_env_overrides("LLM_CONTEXT_WINDOW" => nil) do
      [ nil, "", "https://api.openai.com/v1", "https://openrouter.ai/api/v1", "http://8.8.8.8/v1", "http://llm.example.com:8080/v1" ]
        .each { |url| assert_equal 128_000, Assistant::TokenBudget.context_window(url), url.inspect }
    end
  end

  test "a set window applies on any endpoint, the environment before the setting" do
    Setting.stubs(:llm_context_window).returns(8192)
    with_env_overrides("LLM_CONTEXT_WINDOW" => nil) do
      assert_equal 8192, Assistant::TokenBudget.context_window("http://localhost:11434/v1")
      assert_equal 8192, Assistant::TokenBudget.context_window(nil)
    end
    with_env_overrides("LLM_CONTEXT_WINDOW" => "16384") do
      assert_equal 16384, Assistant::TokenBudget.context_window(nil)
    end
  end

  test "the prompt's lists shorten to counts only on a small window" do
    with_env_overrides("LLM_CONTEXT_WINDOW" => nil, "OPENAI_URI_BASE" => "http://localhost:11434/v1") do
      assert Assistant::TokenBudget.small_context?
    end
    with_env_overrides("LLM_CONTEXT_WINDOW" => nil, "OPENAI_URI_BASE" => "https://proxy.example.com/v1") do
      assert_not Assistant::TokenBudget.small_context?
    end
  end

  test "the effort is the environment's, else the setting's, else none" do
    with_env_overrides("LLM_REASONING_EFFORT" => nil) do
      assert_nil Assistant::TokenBudget.reasoning_effort
      Setting.stubs(:llm_reasoning_effort).returns("high")
      assert_equal "high", Assistant::TokenBudget.reasoning_effort
    end
    with_env_overrides("LLM_REASONING_EFFORT" => "Medium") do
      assert_equal "medium", Assistant::TokenBudget.reasoning_effort
    end
  end
end
