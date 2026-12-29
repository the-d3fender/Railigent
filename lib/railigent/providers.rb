# frozen_string_literal: true

module Railigent
  module Providers
    # Registry and resolver for built-in and custom AI providers.
    class << self
      def registry
        @registry ||= default_registry
      end

      def register(name, provider_class)
        unless provider_class.is_a?(Class) && provider_class <= Base
          raise ConfigurationError, "Custom provider #{provider_class.inspect} must inherit from Railigent::Providers::Base"
        end

        registry[name.to_sym] = provider_class
      end

      def unregister(name)
        registry.delete(name.to_sym)
      end

      def registered?(name)
        registry.key?(name.to_sym)
      end

      def registered
        registry.keys
      end

      def reset_registry!
        @registry = default_registry
      end

      def resolve(name_or_instance, config: nil)
        return name_or_instance if name_or_instance.is_a?(Base)

        key = name_or_instance.to_sym
        klass = registry[key]
        unless klass
          raise ProviderNotFoundError,
                "Unknown provider :#{key}. Registered providers: #{registered.map { |p| ":#{p}" }.join(", ")}"
        end

        provider_cfg = Railigent.configuration.provider_config(key)
        provider_cfg = provider_cfg.merge(config.transform_keys(&:to_sym)) if config.is_a?(Hash)
        klass.new(provider_cfg)
      end

      private

      def default_registry
        {
          ollama: Ollama,
          openai: OpenAI,
          anthropic: Anthropic,
          gemini: Gemini,
          mock: Mock
        }
      end
    end
  end
end
