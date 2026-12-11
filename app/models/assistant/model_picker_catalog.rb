# frozen_string_literal: true

require "digest"
require "json"
require "uri"

module Assistant
  # View-facing catalog of grouped chat model families and supported thinking
  # effort tiers for the per-thread model picker.
  class ModelPickerCatalog
    Tier = Data.define(:key, :label)
    Family = Data.define(:slug, :label, :provider_key, :provider_label, :tiers, :default_tier, :default, :model_ids) do
      def default?
        default
      end

      def supports_effort?
        tiers.any?
      end

      def resolve_tier(requested_tier = nil)
        return nil unless supports_effort?
        return requested_tier if requested_tier.present? && tiers.include?(requested_tier)

        default_tier.presence || (tiers.include?("high") ? "high" : tiers.first)
      end

      def model_id_for(tier = nil)
        resolved = resolve_tier(tier)
        if resolved.present?
          model_ids.fetch(resolved, "#{slug}-#{resolved}")
        else
          model_ids.fetch("base", slug)
        end
      end
    end

    Group = Data.define(:key, :label, :families)

    TIER_ORDER = %w[low medium high xhigh].freeze
    EFFORT_SUFFIX_PATTERN = /\A(.+)-(low|medium|high|xhigh)\z/i

    PROVIDER_GROUPS = [
      [ "antigravity", "Antigravity" ],
      [ "anthropic", "Anthropic" ],
      [ "openai", "OpenAI" ],
      [ "other", nil ]
    ].freeze

    CACHE_KEY_PREFIX = "assistant/model_picker_catalog/models/v1"
    CACHE_TTL = 5.minutes
    OPEN_TIMEOUT_SECONDS = 3
    READ_TIMEOUT_SECONDS = 5

    NATIVE_OPENAI_MODELS = %w[gpt-4.1 gpt-4.1-mini gpt-4o o3].freeze
    NATIVE_ANTHROPIC_MODELS = %w[claude-opus-4-6 claude-sonnet-4-6 claude-haiku-4-5].freeze

    EXCLUDED_MODEL_PATTERNS = [
      /\Aultra\//i,
      /(?:\A|[-_\/])image(?:n|[-_.]|\z)/i,
      /nano-banana/i,
      /\Atab_/i,
      /-sonar(?:[-_.]|\z)/i,
      /-orchestrator(?:[-_.]|\z)/i,
      /-tiered(?:[-_.]|\z)/i,
      /-preview(?:[-_.]|\z)/i,
      /\Acodex-auto-review\z/i,
      /(?:\A|[-_\/])(?:text-)?embed(?:ding)?(?:[-_.]|\z)/i,
      /\Awhisper(?:[-_.]|\z)/i,
      /\Atts(?:[-_.]|\z)/i,
      /\Adall-e(?:[-_.]|\z)/i,
      /\Aomni-moderation(?:[-_.]|\z)/i
    ].freeze

    DATED_SNAPSHOT_PATTERN = /(?:-\d{8}|-\d{4}-\d{2}-\d{2})(?:-(?:low|medium|high|xhigh))?\z/i
    NUMERIC_VERSION_TOKEN = /\A(?:0|[1-9]\d?)\z/
    KNOWN_TOKENS = {
      "ai" => "AI",
      "deepseek" => "DeepSeek",
      "gpt" => "GPT",
      "openai" => "OpenAI",
      "oss" => "OSS",
      "xl" => "XL"
    }.freeze

    class << self
      def effort_encoded?(model_id)
        model_id.to_s.match?(EFFORT_SUFFIX_PATTERN)
      end

      def for_chat(chat = nil)
        default_model = Chat.default_model
        pinned_model = chat&.ai_model.presence
        discover(
          selected_model: pinned_model,
          default_model: default_model,
          pinned: pinned_model.present? && pinned_model != default_model
        )
      end

      def discover(selected_model: nil, default_model: Chat.default_model, pinned: false)
        entries, gateway_discovered = discover_entries_with_status
        from_entries(
          entries,
          default_model: default_model,
          selected_model: selected_model,
          pinned: pinned,
          gateway_discovered: gateway_discovered
        )
      end

      # Resolves which configured Sure provider (:openai, :anthropic, etc.) owns
      # `model_id` from the discovered/configured catalog and reports whether a
      # custom OpenAI-compatible gateway's `/models` discovery succeeded.
      def provider_route_for(model_id, providers: nil)
        target = model_id.to_s.strip
        return { provider_key: nil, gateway_discovered: false } if target.blank?

        entries, gateway_discovered = discover_entries_with_status(providers: providers)
        matched = entries.find { |entry| entry[:id] == target && entry[:configured_provider].present? }
        {
          provider_key: matched&.dig(:configured_provider),
          gateway_discovered: gateway_discovered
        }
      end

      def from_entries(entries, default_model: Chat.default_model, selected_model: nil, pinned: false, gateway_discovered: false)
        resolved_default = default_model.to_s.strip.presence || Chat.default_model
        resolved_selected = selected_model.to_s.strip.presence

        normalized = normalize_entries(entries)
        unless normalized.any? { |entry| entry[:id] == resolved_default }
          normalized << { id: resolved_default, owned_by: nil, configured_provider: nil }
        end

        configured_providers = build_provider_map(normalized)

        preserved_ids = [ resolved_default, resolved_selected ].compact
        filtered = normalized.reject { |entry| excluded_model?(entry[:id], preserved_ids: preserved_ids) }
        families_by_group = build_families_by_group(filtered, default_model: resolved_default)

        groups = PROVIDER_GROUPS.filter_map do |key, label|
          group_families = families_by_group[key]
          next if group_families.blank?

          Group.new(
            key: key,
            label: provider_group_label(key, label),
            families: sort_families(group_families)
          )
        end

        all_families = groups.flat_map(&:families)
        selected_family, selected_tier = resolve_selection(
          all_families,
          selected_model: resolved_selected,
          default_model: resolved_default
        )
        is_pinned = pinned && resolved_selected.present? && selected_family.model_ids.values.include?(resolved_selected)

        new(
          groups: groups,
          selected_family_slug: selected_family.slug,
          selected_tier_key: selected_tier,
          pinned: is_pinned,
          configured_providers: configured_providers,
          gateway_discovered: gateway_discovered
        )
      end

      def humanize_family_name(raw_family)
        base = strip_vendor_prefix(raw_family.to_s.strip)
        base = base.sub(/(?:-\d{8}|-\d{4}-\d{2}-\d{2})\z/, "")
        tokens = merge_version_tokens(base.split(/[-_]+/).reject(&:empty?))
        return raw_family.to_s if tokens.empty?

        formatted = tokens.map { |token| format_token(token) }
        if formatted.length >= 2 && formatted[0] == "GPT" && formatted[1].match?(/\A\d/)
          formatted = [ "GPT-#{formatted[1]}", *formatted[2..] ]
        end
        formatted.join(" ")
      end

      private
        def discover_entries_with_status(providers: nil)
          providers_by_key = providers || configured_llm_providers_by_key
          entries = []
          gateway_discovered = false

          providers_by_key.each do |provider_key, provider|
            if provider.is_a?(Provider::Openai)
              provider_entries, discovered = entries_for_openai(provider)
              gateway_discovered ||= discovered
              entries.concat(provider_entries)
            elsif provider.is_a?(Provider::Anthropic)
              entries.concat(entries_for_anthropic(provider))
            elsif provider.respond_to?(:default_model) && provider.default_model.present?
              entries << { id: provider.default_model, owned_by: nil, configured_provider: provider_key }
            end
          end

          [ entries, gateway_discovered ]
        end

        def configured_llm_providers_by_key
          Provider::Registry.llm_provider_order.each_with_object({}) do |key, map|
            provider = begin
              Provider::Registry.get_provider(key)
            rescue Provider::Error => e
              Rails.logger.warn("[Assistant::ModelPickerCatalog] Failed to load configured LLM provider #{key}: #{e.message}")
              nil
            end
            map[key] = provider if provider
          end
        end

        def entries_for_openai(provider)
          if provider.custom_provider?
            endpoint = Ai::Config.current.endpoint(:openai_compatible)
            discovered = endpoint&.base_url.present? ? fetch_gateway_models(endpoint) : nil
            if discovered.present?
              return [ discovered.map { |entry| entry.merge(configured_provider: :openai) }, true ]
            end

            fallback = provider.default_model.present? ? [ { id: provider.default_model, owned_by: nil, configured_provider: :openai } ] : []
            [ fallback, false ]
          else
            ids = [ provider.default_model, *NATIVE_OPENAI_MODELS ].compact_blank.uniq
            [ ids.map { |id| { id: id, owned_by: "openai", configured_provider: :openai } }, false ]
          end
        end

        def entries_for_anthropic(provider)
          if provider.custom_endpoint?
            provider.default_model.present? ? [ { id: provider.default_model, owned_by: "anthropic", configured_provider: :anthropic } ] : []
          else
            ids = [ provider.default_model, *NATIVE_ANTHROPIC_MODELS ].compact_blank.uniq
            ids.map { |id| { id: id, owned_by: "anthropic", configured_provider: :anthropic } }
          end
        end

        def fetch_gateway_models(endpoint)
          url = models_url_for(endpoint.base_url)
          cache_key = gateway_cache_key(endpoint, url)

          cached = Rails.cache.read(cache_key)
          return normalize_entries(cached) if cached.is_a?(Array) && cached.any?

          conn = Ai::Transport::Http.faraday(url, timeout: READ_TIMEOUT_SECONDS)
          conn.options.open_timeout = OPEN_TIMEOUT_SECONDS
          response = conn.get(url) do |req|
            req.headers["Accept"] = "application/json"
            if endpoint.api_key.present? && endpoint.api_key != Ai::Transport::Http::NO_KEY
              req.headers["Authorization"] = "Bearer #{endpoint.api_key}"
            end
            Ai::Transport::Http.headers(endpoint).each { |key, value| req.headers[key] = value }
          end

          unless response.success?
            Rails.logger.warn(
              "[Assistant::ModelPickerCatalog] Gateway model discovery returned HTTP #{response.status} " \
              "for #{Ai::Instrumentation::Redactor.url(url)}"
            )
            return nil
          end

          parsed = JSON.parse(response.body.to_s)
          unless parsed.is_a?(Hash) && parsed["data"].is_a?(Array)
            Rails.logger.warn(
              "[Assistant::ModelPickerCatalog] Gateway model discovery returned invalid payload " \
              "for #{Ai::Instrumentation::Redactor.url(url)}"
            )
            return nil
          end

          entries = parsed["data"].filter_map do |item|
            next unless item.is_a?(Hash)

            id = item["id"].to_s.strip
            next if id.blank?

            { "id" => id, "owned_by" => item["owned_by"].to_s.strip.presence }
          end

          return nil if entries.empty?

          Rails.cache.write(cache_key, entries, expires_in: CACHE_TTL)
          normalize_entries(entries)
        rescue Faraday::Error, JSON::ParserError, URI::InvalidURIError, SocketError, SystemCallError, IOError, Timeout::Error => e
          Rails.logger.warn(
            "[Assistant::ModelPickerCatalog] Gateway model discovery failed for " \
            "#{Ai::Instrumentation::Redactor.url(endpoint.base_url)}: #{e.class}: #{e.message}"
          )
          nil
        end

        def models_url_for(base_url)
          uri = URI.parse(Ai::Transport::Http.compatible_base(base_url))
          uri.path = "#{uri.path.to_s.sub(%r{/+\z}, "")}/models"
          uri.to_s
        end

        def gateway_cache_key(endpoint, url)
          headers = Ai::Transport::Http.headers(endpoint).sort.to_json
          digest = Digest::SHA256.hexdigest([ url, endpoint.api_key.to_s, headers ].join("\0"))
          "#{CACHE_KEY_PREFIX}/#{digest}"
        end

        def normalize_entries(entries)
          Array(entries).filter_map do |entry|
            if entry.is_a?(Hash)
              id = (entry[:id] || entry["id"]).to_s.strip
              owned_by = (entry[:owned_by] || entry["owned_by"]).to_s.strip.presence
              configured_provider = (entry[:configured_provider] || entry["configured_provider"])&.to_sym
            else
              id = entry.to_s.strip
              owned_by = nil
              configured_provider = nil
            end
            next if id.blank?

            { id: id, owned_by: owned_by, configured_provider: configured_provider }
          end
        end

        def build_provider_map(entries)
          entries.each_with_object({}) do |entry, map|
            next if entry[:configured_provider].blank?

            map[entry[:id]] ||= entry[:configured_provider]
          end
        end

        def excluded_model?(id, preserved_ids:)
          return false if preserved_ids.include?(id)
          return true if EXCLUDED_MODEL_PATTERNS.any? { |pattern| id.match?(pattern) }

          id.match?(DATED_SNAPSHOT_PATTERN)
        end

        def build_families_by_group(entries, default_model:)
          buckets = {}

          entries.each do |entry|
            raw_family, tier = split_effort_tier(entry[:id])
            slug = family_slug(raw_family)
            next if slug.blank?

            bucket = buckets[slug] ||= {
              slug: slug,
              raw_family: raw_family,
              owned_bys: [],
              model_ids: {}
            }

            bucket[:owned_bys] << entry[:owned_by] if entry[:owned_by].present?
            key = tier || "base"
            bucket[:model_ids][key] ||= entry[:id]
            # Prefer a non-prefixed canonical family name when merging duplicates.
            if bucket[:raw_family].include?("/") && !raw_family.include?("/")
              bucket[:raw_family] = raw_family
            end
          end

          grouped = Hash.new { |hash, key| hash[key] = [] }

          buckets.each_value do |bucket|
            provider_key, provider_label = classify_provider(bucket[:raw_family], bucket[:owned_bys])
            tiers = TIER_ORDER.select { |tier| bucket[:model_ids].key?(tier) }
            default_tier = tiers.include?("high") ? "high" : tiers.first
            is_default = bucket[:model_ids].values.include?(default_model)

            grouped[provider_key] << Family.new(
              slug: bucket[:slug],
              label: humanize_family_name(bucket[:raw_family]),
              provider_key: provider_key,
              provider_label: provider_label,
              tiers: tiers,
              default_tier: default_tier,
              default: is_default,
              model_ids: bucket[:model_ids]
            )
          end

          grouped
        end

        def split_effort_tier(model_id)
          if (match = model_id.match(EFFORT_SUFFIX_PATTERN))
            [ match[1], match[2].downcase ]
          else
            [ model_id, nil ]
          end
        end

        def family_slug(raw_family)
          strip_vendor_prefix(raw_family).downcase.gsub(/[^a-z0-9]+/, "-").gsub(/\A-|-\z/, "")
        end

        def strip_vendor_prefix(name)
          name.sub(%r{\A[^/]+/}, "")
        end

        def classify_provider(raw_family, owned_bys)
          base = strip_vendor_prefix(raw_family).downcase
          return [ "anthropic", "Anthropic" ] if base.match?(/\A(?:[a-z]+\.)*claude(?:[-.]|\z)/)
          return [ "antigravity", "Antigravity" ] if base.match?(/\Agemini(?:[-.]|\z)/)
          return [ "openai", "OpenAI" ] if base.match?(/\A(?:gpt-|o[134](?:[-.]|\z))/)

          owners = owned_bys.map(&:downcase)
          return [ "antigravity", "Antigravity" ] if owners.any? { |owner| owner.match?(/antigravity|google/) }
          return [ "anthropic", "Anthropic" ] if owners.any? { |owner| owner.include?("anthropic") }
          return [ "openai", "OpenAI" ] if owners.any? { |owner| owner.include?("openai") }

          [ "other", other_provider_label ]
        end

        def other_provider_label
          I18n.t("messages.model_picker.providers.other", default: "Other")
        end

        def provider_group_label(key, default_label)
          key == "other" ? other_provider_label : default_label
        end

        def sort_families(families)
          families.sort_by { |family| [ -primary_version(family.label), family.label.downcase ] }
        end

        def primary_version(label)
          match = label.match(/\d+(?:\.\d+)?/)
          match ? match[0].to_f : 0.0
        end

        def merge_version_tokens(tokens)
          merged = []
          index = 0

          while index < tokens.length
            current = tokens[index]
            nxt = tokens[index + 1]
            if current.match?(NUMERIC_VERSION_TOKEN) && nxt&.match?(NUMERIC_VERSION_TOKEN)
              merged << "#{current}.#{nxt}"
              index += 2
            else
              merged << current
              index += 1
            end
          end

          merged
        end

        def format_token(token)
          down = token.downcase
          return KNOWN_TOKENS[down] if KNOWN_TOKENS.key?(down)
          return down if down.match?(/\Ao\d+\z/)
          return token.upcase if down.match?(/\A\d+(?:\.\d+)?[bm]\z/)
          return token.upcase if down.match?(/\A[rv]\d+(?:\.\d+)?\z/)
          return token if down.match?(/\A\d+(?:\.\d+)?[a-z]?\z/)

          token.capitalize
        end

        def resolve_selection(families, selected_model:, default_model:)
          [ selected_model, default_model ].compact.each do |candidate|
            family = families.find { |item| item.model_ids.values.include?(candidate) }
            next unless family

            matched_key = family.model_ids.key(candidate)
            return [ family, nil ] if matched_key == "base"

            tier = TIER_ORDER.include?(matched_key) ? matched_key : family.resolve_tier(nil)
            return [ family, tier ]
          end

          fallback = families.first
          tier = fallback.model_ids.key?("base") ? nil : fallback.resolve_tier(nil)
          [ fallback, tier ]
        end
    end

    attr_reader :groups, :selected_family_slug, :selected_tier_key

    def initialize(groups:, selected_family_slug:, selected_tier_key: nil, pinned: false, configured_providers: {}, gateway_discovered: false)
      @groups = groups
      @selected_family_slug = selected_family_slug
      @selected_tier_key =
        if selected_tier_key.present?
          selected_family.resolve_tier(selected_tier_key)
        elsif selected_family.model_ids.key?("base")
          nil
        else
          selected_family.resolve_tier(nil)
        end
      @pinned = pinned
      @configured_providers = configured_providers
      @gateway_discovered = gateway_discovered
    end

    def pinned?
      @pinned
    end

    def gateway_discovered?
      @gateway_discovered
    end

    def configured_provider_for(model_id)
      @configured_providers[model_id.to_s]
    end

    def families
      @families ||= groups.flat_map(&:families)
    end

    def selected_family
      families.find { |family| family.slug == selected_family_slug } || families.first
    end

    def selected_model_id
      if selected_tier_key.present?
        selected_family.model_id_for(selected_tier_key)
      elsif selected_family.model_ids.key?("base")
        selected_family.model_ids.fetch("base")
      else
        selected_family.model_id_for(nil)
      end
    end

    def input_value
      pinned? ? selected_model_id : ""
    end

    def model_available?(model_id)
      return false if model_id.blank?

      families.any? { |family| family.model_ids.values.include?(model_id.to_s) }
    end

    def trigger_label
      if selected_family.supports_effort? && selected_tier_key.present?
        "#{selected_family.label} · #{tier_label(selected_tier_key)}"
      else
        selected_family.label
      end
    end

    def all_tiers
      @all_tiers ||= TIER_ORDER.map { |key| Tier.new(key: key, label: tier_label(key)) }
    end

    def tier_label(key)
      I18n.t("messages.model_picker.tiers.#{key}", default: key.to_s.capitalize)
    end

    def client_payload
      {
        selectedFamily: selected_family.slug,
        selectedTier: selected_tier_key,
        pinned: pinned?,
        tierLabels: all_tiers.each_with_object({}) { |tier, map| map[tier.key] = tier.label },
        families: families.each_with_object({}) do |family, map|
          map[family.slug] = {
            slug: family.slug,
            label: family.label,
            provider: family.provider_key,
            tiers: family.tiers,
            defaultTier: family.resolve_tier,
            modelIds: family.model_ids
          }
        end
      }
    end
  end
end
