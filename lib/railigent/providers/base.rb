# frozen_string_literal: true

require "json"
require "securerandom"

module Railigent
  module Providers
    # Base class for all Railigent AI provider adapters.
    #
    # Custom providers should inherit from Railigent::Providers::Base and implement #chat.
    class Base
      attr_reader :config

      def initialize(config = {})
        @config = normalize_config(config)
      end

      def provider_name
        self.class.name.split("::").last.downcase.to_sym
      end

      def supports_streaming?
        true
      end

      def supports_tools?
        true
      end

      # Executes a chat completion request.
      #
      # @param messages [Array<Hash>] normalized messages ({ role:, content:, tool_calls:, tool_call_id:, name: })
      # @param model [String] model identifier
      # @param tools [Array<Hash>] normalized tool schemas ({ name:, description:, parameters: })
      # @param system [String, nil] system instructions
      # @param temperature [Float, nil]
      # @param max_tokens [Integer, nil]
      # @param stream [Boolean] whether to stream chunks to the provided block
      # @return [Railigent::Providers::Response]
      def chat(messages:, model:, tools: [], system: nil, temperature: nil, max_tokens: nil, stream: false, &block)
        raise NotImplementedError, "#{self.class.name} must implement #chat"
      end

      protected

      def http_client
        @http_client ||= HTTPClient.new(
          base_url: base_url,
          provider: provider_name,
          timeout: config[:timeout],
          open_timeout: config[:open_timeout],
          max_retries: config[:max_retries],
          retry_base_delay: config[:retry_base_delay]
        )
      end

      def base_url
        config[:base_url] || raise(ConfigurationError, "base_url is required for provider #{provider_name}")
      end

      # Resolves an API key from explicit provider config, environment variable, or Rails credentials.
      def resolve_api_key(env_key:, credential_paths: [], required: true)
        key = config[:api_key]
        key = ENV[env_key] if blank?(key) && env_key
        key = resolve_rails_credential(credential_paths) if blank?(key)

        if blank?(key) && required
          raise AuthenticationError.new(
            "Missing API key for provider #{provider_name}. " \
            "Set #{env_key}, configure Rails credentials, or call " \
            "Railigent.configuration.configure_provider(:#{provider_name}, api_key: ...).",
            provider: provider_name
          )
        end

        blank?(key) ? nil : key.to_s
      end

      def resolve_rails_credential(paths)
        return nil unless defined?(Rails) && Rails.respond_to?(:application) && Rails.application

        credentials = Rails.application.credentials
        return nil unless credentials

        paths.each do |path|
          value = credentials.dig(*path)
          return value unless blank?(value)
        end
        nil
      rescue StandardError
        nil
      end

      def parse_tool_arguments(raw_args)
        case raw_args
        when Hash
          raw_args
        when String
          return {} if raw_args.strip.empty?

          JSON.parse(raw_args)
        when nil
          {}
        else
          raise InvalidResponseError.new(
            "Unexpected tool arguments type #{raw_args.class} from #{provider_name}",
            provider: provider_name
          )
        end
      rescue JSON::ParserError => e
        raise InvalidResponseError.new(
          "Invalid JSON tool arguments from #{provider_name}: #{e.message}",
          provider: provider_name
        )
      end

      def build_usage(model:, input_tokens:, output_tokens:, total_tokens: nil)
        cost = Railigent.configuration.estimate_cost(
          model: model,
          input_tokens: input_tokens.to_i,
          output_tokens: output_tokens.to_i
        )
        Execution::Usage.new(
          input_tokens: input_tokens.to_i,
          output_tokens: output_tokens.to_i,
          total_tokens: total_tokens,
          estimated_cost: cost
        )
      end

      def normalize_config(cfg)
        return {} unless cfg.is_a?(Hash)

        cfg.transform_keys(&:to_sym)
      end

      def blank?(value)
        value.nil? || (value.respond_to?(:empty?) && value.empty?) || value.to_s.strip.empty?
      end
    end
  end
end
