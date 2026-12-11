module Assistant::Provided
  extend ActiveSupport::Concern

  def self.provider_for_model(ai_model)
    return nil if ai_model.blank?

    Provider::Registry.llm_provider_order.each do |name|
      provider = begin
        Provider::Registry.get_provider(name)
      rescue Provider::Error
        nil
      end
      return provider if provider&.supports_model?(ai_model)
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
