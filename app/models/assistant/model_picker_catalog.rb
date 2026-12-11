# frozen_string_literal: true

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

    attr_reader :groups, :selected_family_slug, :selected_tier_key

    def initialize(groups:, selected_family_slug:, selected_tier_key: nil)
      @groups = groups
      @selected_family_slug = selected_family_slug
      @selected_tier_key = selected_family.resolve_tier(selected_tier_key)
    end

    def families
      @families ||= groups.flat_map(&:families)
    end

    def selected_family
      families.find { |family| family.slug == selected_family_slug } || families.first
    end

    def selected_model_id
      selected_family.model_id_for(selected_tier_key)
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
