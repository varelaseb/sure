require "ipaddr"

# The assistant's budget: its context window and thinking effort, each the instance's set value
# (ENV, else Setting), the window else assumed from where the endpoint runs.
module Assistant::TokenBudget
  module_function

  # The window assumed for a model on the box or its local network, a guard for small local models.
  DEFAULT_CONTEXT_WINDOW = 2048
  # The window assumed for any other endpoint, OpenAI's own included.
  CLOUD_CONTEXT_WINDOW = 128_000
  EFFORT = /\A[a-z]{1,16}\z/

  # base_url: the OpenAI-compatible endpoint's; blank means OpenAI's own.
  def context_window(base_url = Ai::LegacyEnvConfig.openai_uri_base)
    explicit_context_window || (local_endpoint?(base_url) ? DEFAULT_CONTEXT_WINDOW : CLOUD_CONTEXT_WINDOW)
  end

  # The window the instance set, or nil.
  def explicit_context_window
    [ ENV["LLM_CONTEXT_WINDOW"], Setting.llm_context_window ].map { _1.to_s.strip.to_i }.find(&:positive?)
  end

  # On the box or its local network: a loopback or private address, or a host name with no dot.
  def local_endpoint?(base_url)
    host = URI.parse(base_url.to_s).host.to_s.delete_prefix("[").delete_suffix("]")
    return false if host.empty?

    address = IPAddr.new(host)
    address.loopback? || address.private?
  rescue IPAddr::InvalidAddressError
    !host.include?(".")
  rescue URI::InvalidURIError
    false
  end

  # The word the assistant's model is asked to think at, or nil to ask for none.
  def reasoning_effort
    [ ENV["LLM_REASONING_EFFORT"], Setting.llm_reasoning_effort ].map { _1.to_s.strip.downcase }.find { _1.match?(EFFORT) }
  end

  # Below this, per-request context like account rosters is collapsed to
  # counts so the volatile tail of the system prompt stays small.
  SMALL_CONTEXT_THRESHOLD = 4096

  def small_context?
    context_window < SMALL_CONTEXT_THRESHOLD
  end
end
