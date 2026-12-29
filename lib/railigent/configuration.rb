# frozen_string_literal: true

module Railigent
  # Global configuration for Railigent.
  #
  #   Railigent.configure do |config|
  #     config.default_provider = :ollama
  #     config.default_model = "llama3.2"
  #     config.max_iterations = 10
  #     config.timeout = 60
  #   end
  class Configuration
    DEFAULT_FILTER_KEYS = %i[
      api_key
      access_token
      authorization
      cookie
      credential
      password
      private_key
      secret
      secret_key
      token
    ].freeze

    DEFAULT_PROVIDERS = {
      ollama: {
        base_url: ENV.fetch("OLLAMA_HOST", "http://localhost:11434")
      },
      openai: {
        base_url: "https://api.openai.com"
      },
      anthropic: {
        base_url: "https://api.anthropic.com",
        api_version: "2023-06-01"
      },
      gemini: {
        base_url: "https://generativelanguage.googleapis.com"
      },
      mock: {}
    }.freeze

    attr_accessor :default_provider,
                  :default_model,
                  :max_iterations,
                  :max_tool_calls,
                  :max_tokens,
                  :max_cost,
                  :temperature,
                  :timeout,
                  :open_timeout,
                  :max_retries,
                  :retry_base_delay,
                  :persistence,
                  :log_prompts,
                  :filter_keys,
                  :logger,
                  :cost_per_million_tokens,
                  :authorization_handler,
                  :approval_handler,
                  :before_tool_call,
                  :after_tool_call,
                  :active_job_queue,
                  :providers

    def initialize
      @default_provider = :ollama
      @default_model = "llama3.2"
      @max_iterations = 10
      @max_tool_calls = 25
      @max_tokens = nil
      @max_cost = nil
      @temperature = nil
      @timeout = 60
      @open_timeout = 10
      @max_retries = 2
      @retry_base_delay = 0.5
      @persistence = :none
      @log_prompts = false
      @filter_keys = DEFAULT_FILTER_KEYS.dup
      @logger = nil
      @cost_per_million_tokens = {}
      @authorization_handler = nil
      @approval_handler = nil
      @before_tool_call = nil
      @after_tool_call = nil
      @active_job_queue = :default
      @providers = deep_dup_providers(DEFAULT_PROVIDERS)
    end

    # Returns merged configuration for the named provider with symbolized keys.
    def provider_config(name)
      key = name.to_sym
      defaults = DEFAULT_PROVIDERS.fetch(key, {})
      overrides = @providers[key] || @providers[key.to_s] || {}
      merged = {}
      defaults.each { |k, v| merged[k.to_sym] = v }
      overrides.each { |k, v| merged[k.to_sym] = v }
      merged
    end

    # Configures options for a specific provider.
    def configure_provider(name, **options)
      key = name.to_sym
      existing = provider_config(key)
      @providers[key] = existing.merge(options.transform_keys(&:to_sym))
    end

    # Validates configuration invariants and raises ConfigurationError if invalid.
    def validate!
      raise ConfigurationError, "default_provider must be present" if default_provider.nil? || default_provider.to_s.strip.empty?
      raise ConfigurationError, "default_model must be present" if default_model.nil? || default_model.to_s.strip.empty?
      raise ConfigurationError, "max_iterations must be a positive integer" unless positive_integer?(max_iterations)
      raise ConfigurationError, "max_tool_calls must be a non-negative integer" unless non_negative_integer?(max_tool_calls)
      raise ConfigurationError, "timeout must be positive" unless positive_number?(timeout)
      raise ConfigurationError, "open_timeout must be positive" unless positive_number?(open_timeout)
      raise ConfigurationError, "max_retries must be a non-negative integer" unless non_negative_integer?(max_retries)
      raise ConfigurationError, "retry_base_delay must be non-negative" unless non_negative_number?(retry_base_delay)

      if !max_tokens.nil? && !positive_integer?(max_tokens)
        raise ConfigurationError, "max_tokens must be a positive integer when configured"
      end

      if !max_cost.nil? && !positive_number?(max_cost)
        raise ConfigurationError, "max_cost must be positive when configured"
      end

      true
    end

    # Estimates cost in USD for a model given input/output token counts.
    def estimate_cost(model:, input_tokens:, output_tokens:)
      rates = @cost_per_million_tokens[model.to_s] || @cost_per_million_tokens[model.to_sym]
      return nil unless rates

      input_rate = rates[:input] || rates["input"] || 0.0
      output_rate = rates[:output] || rates["output"] || 0.0
      ((input_tokens.to_f / 1_000_000.0) * input_rate) + ((output_tokens.to_f / 1_000_000.0) * output_rate)
    end

    # Redact sensitive values so API keys never leak in console output or logs.
    def inspect
      sanitized_providers = @providers.transform_values do |opts|
        next opts unless opts.is_a?(Hash)

        opts.each_with_object({}) do |(k, v), acc|
          acc[k] = sensitive_key?(k) ? "[FILTERED]" : v
        end
      end

      "#<#{self.class.name} default_provider=#{@default_provider.inspect} " \
        "default_model=#{@default_model.inspect} max_iterations=#{@max_iterations} " \
        "timeout=#{@timeout} persistence=#{@persistence.inspect} " \
        "log_prompts=#{@log_prompts} providers=#{sanitized_providers.inspect}>"
    end

    private

    def sensitive_key?(key)
      normalized = key.to_s.downcase
      @filter_keys.any? { |pattern| normalized.include?(pattern.to_s.downcase) }
    end

    def deep_dup_providers(hash)
      hash.each_with_object({}) do |(k, v), acc|
        acc[k] = v.is_a?(Hash) ? v.dup : v
      end
    end

    def positive_integer?(value)
      value.is_a?(Integer) && value.positive?
    end

    def non_negative_integer?(value)
      value.is_a?(Integer) && value >= 0
    end

    def positive_number?(value)
      value.is_a?(Numeric) && value.positive?
    end

    def non_negative_number?(value)
      value.is_a?(Numeric) && value >= 0
    end
  end
end
