module Assistant::Provided
  extend ActiveSupport::Concern

  def self.provider_for_model(ai_model)
    return nil if ai_model.blank?

    providers_by_key = {}
    Provider::Registry.llm_provider_order.each do |name|
      provider = begin
        Provider::Registry.get_provider(name)
      rescue Provider::Error
        nil
      end
      providers_by_key[name] = provider if provider
    end

    return nil if providers_by_key.empty?

    providers_by_key.each_value do |provider|
      if provider.respond_to?(:default_model) && provider.default_model == ai_model && provider.supports_model?(ai_model)
        return provider
      end
    end

    route = Assistant::ModelPickerCatalog.provider_route_for(ai_model, providers: providers_by_key)
    if route[:provider_key] && (mapped_provider = providers_by_key[route[:provider_key]])
      return mapped_provider if mapped_provider.supports_model?(ai_model)
    end

    providers_by_key.each_value do |provider|
      if provider.is_a?(Provider::Openai) && provider.custom_provider? && route[:gateway_discovered]
        next
      end

      return provider if provider.supports_model?(ai_model)
    end
    nil
  end

  def get_model_provider(ai_model)
    Assistant::Provided.provider_for_model(ai_model)
  end

  private
    def registry
      @registry ||= Provider::Registry.for_concept(:llm)
    end
end
