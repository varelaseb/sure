# frozen_string_literal: true

require "test_helper"

class Assistant::ModelPickerCatalogTest < ActiveSupport::TestCase
  JSON_HEADERS = { "Content-Type" => "application/json" }.freeze

  test "discovers gateway models, filters noise, deduplicates Claude across providers, and groups effort tiers" do
    gateway_models = [
      { "id" => "gemini-4-neon-low", "owned_by" => "antigravity" },
      { "id" => "gemini-4-neon-medium", "owned_by" => "antigravity" },
      { "id" => "gemini-4-neon-high", "owned_by" => "antigravity" },
      { "id" => "gemini-4-neon-xhigh", "owned_by" => "antigravity" },
      { "id" => "gemini-4-carbon-low", "owned_by" => "antigravity" },
      { "id" => "gemini-4-carbon-medium", "owned_by" => "antigravity" },
      { "id" => "gemini-4-carbon-high", "owned_by" => "antigravity" },
      { "id" => "gemini-4-hydrogen-low", "owned_by" => "antigravity" },
      { "id" => "gemini-4-hydrogen-high", "owned_by" => "antigravity" },
      { "id" => "gemini-3-flash", "owned_by" => "antigravity" },
      { "id" => "gemini-3.5-flash-lite", "owned_by" => "antigravity" },
      { "id" => "claude-opus-5-5", "owned_by" => "anthropic" },
      { "id" => "claude-opus-5-5-low", "owned_by" => "antigravity" },
      { "id" => "claude-opus-5-5-medium", "owned_by" => "antigravity" },
      { "id" => "claude-opus-5-5-high", "owned_by" => "antigravity" },
      { "id" => "claude-sonnet-5-5-low", "owned_by" => "antigravity" },
      { "id" => "claude-sonnet-5-5-high", "owned_by" => "antigravity" },
      { "id" => "gpt-6.2-astra", "owned_by" => "openai" },
      { "id" => "gpt-6-luna", "owned_by" => "openai" },
      { "id" => "gpt-4.1", "owned_by" => "openai" },
      { "id" => "qwen3-32b", "owned_by" => "local" },
      # Noise and non-chat entries to exclude
      { "id" => "ultra/claude-opus-5-5", "owned_by" => "antigravity" },
      { "id" => "gemini-3-pro-image", "owned_by" => "antigravity" },
      { "id" => "nano-banana-pro", "owned_by" => "antigravity" },
      { "id" => "tab_flash_lite", "owned_by" => "antigravity" },
      { "id" => "gemini-3-flash-sonar", "owned_by" => "antigravity" },
      { "id" => "gemini-orchestrator-v2", "owned_by" => "antigravity" },
      { "id" => "gemini-4-tiered", "owned_by" => "antigravity" },
      { "id" => "gemini-3-pro-preview", "owned_by" => "antigravity" },
      { "id" => "codex-auto-review", "owned_by" => "openai" },
      { "id" => "text-embedding-3-small", "owned_by" => "openai" },
      { "id" => "gemini-embedding-001", "owned_by" => "google" },
      { "id" => "whisper-1", "owned_by" => "openai" },
      { "id" => "tts-1-hd", "owned_by" => "openai" },
      { "id" => "dall-e-3", "owned_by" => "openai" },
      { "id" => "omni-moderation-latest", "owned_by" => "openai" },
      # Dated legacy snapshots to exclude
      { "id" => "claude-3-5-haiku-20241022", "owned_by" => "anthropic" },
      { "id" => "claude-opus-4-20250514", "owned_by" => "anthropic" },
      { "id" => "gpt-4.1-2025-04-14", "owned_by" => "openai" }
    ]

    stub_request(:get, "https://gateway.example.test/v1/models")
      .with(headers: { "Authorization" => "Bearer gw-secret", "X-Gateway-Tenant" => "sure" })
      .to_return(status: 200, headers: JSON_HEADERS, body: { data: gateway_models }.to_json)

    with_env_overrides(
      OPENAI_ACCESS_TOKEN: "gw-secret",
      OPENAI_URI_BASE: "https://gateway.example.test",
      OPENAI_MODEL: "claude-opus-5-5-high",
      OPENAI_EXTRA_HEADERS: '{"X-Gateway-Tenant":"sure","X-Session":"{session_id}"}',
      ANTHROPIC_ACCESS_TOKEN: nil,
      ANTHROPIC_API_KEY: nil
    ) do
      catalog = Assistant::ModelPickerCatalog.discover(selected_model: "gemini-4-carbon-medium")

      assert_equal %w[antigravity anthropic openai other], catalog.groups.map(&:key)
      assert_equal [ "Antigravity", "Anthropic", "OpenAI", "Other" ], catalog.groups.map(&:label)

      antigravity_labels = catalog.groups.find { |g| g.key == "antigravity" }.families.map(&:label)
      assert_includes antigravity_labels, "Gemini 4 Neon"
      assert_includes antigravity_labels, "Gemini 4 Carbon"
      assert_includes antigravity_labels, "Gemini 4 Hydrogen"
      assert_includes antigravity_labels, "Gemini 3 Flash"
      assert_includes antigravity_labels, "Gemini 3.5 Flash Lite"

      anthropic_families = catalog.groups.find { |g| g.key == "anthropic" }.families
      assert_equal [ "Claude Opus 5.5", "Claude Sonnet 5.5" ], anthropic_families.map(&:label)

      opus = anthropic_families.find { |f| f.slug == "claude-opus-5-5" }
      assert opus.default?
      assert_equal %w[low medium high], opus.tiers
      assert_equal "high", opus.default_tier
      assert_equal "claude-opus-5-5", opus.model_ids["base"]
      assert_equal "claude-opus-5-5-high", opus.model_ids["high"]
      assert_equal "claude-opus-5-5-low", opus.model_ids["low"]

      openai_labels = catalog.groups.find { |g| g.key == "openai" }.families.map(&:label)
      assert_equal [ "GPT-6.2 Astra", "GPT-6 Luna", "GPT-4.1" ], openai_labels

      other_labels = catalog.groups.find { |g| g.key == "other" }.families.map(&:label)
      assert_equal [ "Qwen3 32B" ], other_labels

      # Excluded noise and snapshots are absent
      all_ids = catalog.families.flat_map { |f| f.model_ids.values }
      %w[
        ultra/claude-opus-5-5 gemini-3-pro-image nano-banana-pro tab_flash_lite
        gemini-3-flash-sonar gemini-orchestrator-v2 gemini-4-tiered gemini-3-pro-preview
        codex-auto-review text-embedding-3-small gemini-embedding-001 whisper-1 tts-1-hd
        dall-e-3 omni-moderation-latest claude-3-5-haiku-20241022 claude-opus-4-20250514
        gpt-4.1-2025-04-14
      ].each do |excluded_id|
        assert_not_includes all_ids, excluded_id
      end

      assert_equal "gemini-4-carbon", catalog.selected_family_slug
      assert_equal "medium", catalog.selected_tier_key
      assert_equal "gemini-4-carbon-medium", catalog.selected_model_id
      assert_equal "Gemini 4 Carbon · Medium", catalog.trigger_label
      assert catalog.model_available?("claude-opus-5-5")
      assert catalog.model_available?("gemini-4-neon-xhigh")
      assert_not catalog.model_available?("gpt-retired")
    end
  end

  test "resolves unsuffixed model on a tiered family without upgrading selected_model_id to -high" do
    entries = [
      { id: "claude-opus-5-5", owned_by: "anthropic", configured_provider: :openai },
      { id: "claude-opus-5-5-low", owned_by: "antigravity", configured_provider: :openai },
      { id: "claude-opus-5-5-medium", owned_by: "antigravity", configured_provider: :openai },
      { id: "claude-opus-5-5-high", owned_by: "antigravity", configured_provider: :openai }
    ]

    catalog = Assistant::ModelPickerCatalog.from_entries(
      entries,
      default_model: "claude-opus-5-5",
      selected_model: "claude-opus-5-5"
    )

    assert_equal "claude-opus-5-5", catalog.selected_family_slug
    assert_nil catalog.selected_tier_key
    assert_equal "claude-opus-5-5", catalog.selected_model_id
    assert_equal "Claude Opus 5.5", catalog.trigger_label
    assert_equal "", catalog.input_value
    assert_not catalog.pinned?
    assert catalog.selected_family.default?
    assert catalog.selected_family.supports_effort?
    assert_equal :openai, catalog.configured_provider_for("claude-opus-5-5-high")
  end

  test "localizes the Other provider group label via I18n" do
    entries = [
      { id: "qwen3-32b", owned_by: "local" }
    ]

    I18n.stubs(:t).with("messages.model_picker.providers.other", default: "Other").returns("Autre")

    catalog = Assistant::ModelPickerCatalog.from_entries(entries, default_model: "qwen3-32b")

    assert_equal [ "Autre" ], catalog.groups.map(&:label)
    assert_equal "Autre", catalog.selected_family.provider_label
  end

  test "keeps dated snapshot when it is the configured default model or active selection" do
    entries = [
      { id: "claude-opus-4-20250514", owned_by: "anthropic" },
      { id: "claude-3-5-haiku-20241022", owned_by: "anthropic" },
      { id: "gemini-4-neon-high", owned_by: "antigravity" }
    ]

    catalog = Assistant::ModelPickerCatalog.from_entries(
      entries,
      default_model: "claude-opus-4-20250514",
      selected_model: "claude-opus-4-20250514"
    )

    assert catalog.model_available?("claude-opus-4-20250514")
    assert_not catalog.model_available?("claude-3-5-haiku-20241022")
    assert_equal "Claude Opus 4", catalog.selected_family.label
    assert catalog.selected_family.default?
  end

  test "falls back to default model when gateway discovery fails and does not cache failures" do
    memory_cache = ActiveSupport::Cache::MemoryStore.new
    Rails.stubs(:cache).returns(memory_cache)

    stub_request(:get, "https://gateway.example.test/v1/models")
      .to_return(status: 503, body: "unavailable")
      .then.to_timeout
      .then.to_return(status: 200, headers: JSON_HEADERS, body: "not-json")
      .then.to_return(
        status: 200,
        headers: JSON_HEADERS,
        body: { data: [ { id: "gemini-4-neon-high", owned_by: "antigravity" }, { id: "gemini-4-carbon-high", owned_by: "antigravity" } ] }.to_json
      )

    with_env_overrides(
      OPENAI_ACCESS_TOKEN: "gw-secret",
      OPENAI_URI_BASE: "https://gateway.example.test/v1",
      OPENAI_MODEL: "gemini-4-neon-high",
      ANTHROPIC_ACCESS_TOKEN: nil,
      ANTHROPIC_API_KEY: nil
    ) do
      # 503 -> fallback to default_model
      c1 = Assistant::ModelPickerCatalog.discover
      assert_equal [ "gemini-4-neon-high" ], c1.families.flat_map { |f| f.model_ids.values }
      assert c1.selected_family.default?

      # Timeout -> fallback to default_model
      c2 = Assistant::ModelPickerCatalog.discover
      assert_equal "gemini-4-neon-high", c2.selected_model_id

      # Invalid JSON -> fallback to default_model
      c3 = Assistant::ModelPickerCatalog.discover
      assert_equal "gemini-4-neon-high", c3.selected_model_id

      # Recovery -> fetches live list and caches it
      c4 = Assistant::ModelPickerCatalog.discover
      assert c4.model_available?("gemini-4-carbon-high")

      # Subsequent call uses cache without hitting gateway again
      c5 = Assistant::ModelPickerCatalog.discover
      assert c5.model_available?("gemini-4-carbon-high")
      assert_requested :get, "https://gateway.example.test/v1/models", times: 4
    end
  end

  test "discovers native OpenAI and Anthropic models without gateway HTTP calls" do
    with_env_overrides(
      OPENAI_ACCESS_TOKEN: "sk-openai",
      OPENAI_URI_BASE: nil,
      OPENAI_MODEL: "gpt-4.1",
      ANTHROPIC_ACCESS_TOKEN: "sk-anthropic",
      ANTHROPIC_BASE_URL: nil,
      ANTHROPIC_MODEL: "claude-sonnet-4-6"
    ) do
      Setting.stubs(:llm_provider).returns("anthropic")
      catalog = Assistant::ModelPickerCatalog.discover

      assert_equal %w[anthropic openai], catalog.groups.map(&:key)
      assert catalog.model_available?("claude-sonnet-4-6")
      assert catalog.model_available?("claude-opus-4-6")
      assert catalog.model_available?("gpt-4.1")
      assert_equal "claude-sonnet-4-6", catalog.selected_model_id
      assert catalog.selected_family.default?
    end
  end

  test "for_chat selects the thread's pinned model when supported and falls back to default otherwise" do
    stub_request(:get, "https://gateway.example.test/v1/models")
      .to_return(
        status: 200,
        headers: JSON_HEADERS,
        body: {
          data: [
            { id: "gemini-4-neon-high", owned_by: "antigravity" },
            { id: "gemini-4-carbon-medium", owned_by: "antigravity" }
          ]
        }.to_json
      )

    with_env_overrides(
      OPENAI_ACCESS_TOKEN: "gw-secret",
      OPENAI_URI_BASE: "https://gateway.example.test/v1",
      OPENAI_MODEL: "gemini-4-neon-high",
      ANTHROPIC_ACCESS_TOKEN: nil,
      ANTHROPIC_API_KEY: nil
    ) do
      pinned_chat = chats(:one)
      pinned_chat.update!(ai_model: "gemini-4-carbon-medium")

      pinned_catalog = Assistant::ModelPickerCatalog.for_chat(pinned_chat)
      assert_equal "gemini-4-carbon-medium", pinned_catalog.selected_model_id
      assert_equal "gemini-4-carbon-medium", pinned_catalog.input_value
      assert pinned_catalog.pinned?
      assert_equal "Gemini 4 Carbon · Medium", pinned_catalog.trigger_label

      unpinned_chat = chats(:two)
      unpinned_catalog = Assistant::ModelPickerCatalog.for_chat(unpinned_chat)
      assert_equal "gemini-4-neon-high", unpinned_catalog.selected_model_id
      assert_equal "", unpinned_catalog.input_value
      assert_not unpinned_catalog.pinned?

      retired_chat = users(:family_admin).chats.create!(title: "Retired", ai_model: "model-no-longer-offered")
      retired_catalog = Assistant::ModelPickerCatalog.for_chat(retired_chat)
      assert_equal "gemini-4-neon-high", retired_catalog.selected_model_id
      assert_equal "", retired_catalog.input_value
      assert_not retired_catalog.pinned?
    end
  end
end
