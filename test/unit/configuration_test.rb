# frozen_string_literal: true

require "test_helper"

class ConfigurationTest < Minitest::Test
  def test_defaults
    config = Railigent.configuration
    assert_equal :ollama, config.default_provider
    assert_equal "llama3.2", config.default_model
    assert_equal 10, config.max_iterations
    assert_equal 25, config.max_tool_calls
    assert_equal 60, config.timeout
    assert_equal 10, config.open_timeout
    assert_equal 2, config.max_retries
    assert_equal :none, config.persistence
    assert_equal false, config.log_prompts
  end

  def test_configure_block
    Railigent.configure do |config|
      config.default_provider = :openai
      config.default_model = "gpt-4o-mini"
      config.max_iterations = 5
      config.timeout = 30
    end

    assert_equal :openai, Railigent.configuration.default_provider
    assert_equal "gpt-4o-mini", Railigent.configuration.default_model
    assert_equal 5, Railigent.configuration.max_iterations
    assert_equal 30, Railigent.configuration.timeout
  end

  def test_validation_rejects_invalid_values
    assert_raises(Railigent::ConfigurationError) do
      Railigent.configure { |c| c.max_iterations = 0 }
    end

    assert_raises(Railigent::ConfigurationError) do
      Railigent.configure { |c| c.timeout = -1 }
    end

    assert_raises(Railigent::ConfigurationError) do
      Railigent.configure { |c| c.default_model = "" }
    end
  end

  def test_provider_config_and_redacted_inspect
    Railigent.configure do |config|
      config.configure_provider(:openai, api_key: "sk-super-secret-value")
    end

    assert_equal "sk-super-secret-value", Railigent.configuration.provider_config(:openai)[:api_key]
    refute_includes Railigent.configuration.inspect, "sk-super-secret-value"
    assert_includes Railigent.configuration.inspect, "[FILTERED]"
  end

  def test_estimate_cost
    Railigent.configure do |config|
      config.cost_per_million_tokens["gpt-4o-mini"] = { input: 0.15, output: 0.60 }
    end

    cost = Railigent.configuration.estimate_cost(model: "gpt-4o-mini", input_tokens: 1_000_000, output_tokens: 500_000)
    assert_in_delta 0.45, cost, 0.0001
    assert_nil Railigent.configuration.estimate_cost(model: "unknown", input_tokens: 100, output_tokens: 100)
  end

  def test_version_is_0_1_0
    assert_equal "0.1.0", Railigent::VERSION
  end
end
