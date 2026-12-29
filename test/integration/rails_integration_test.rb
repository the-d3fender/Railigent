# frozen_string_literal: true

require "test_helper"
require "logger"
require "stringio"
require "rails"
require "railigent/railtie"

class RailsIntegrationTest < Minitest::Test
  def test_railtie_is_registered_and_configures_railigent
    assert_includes Rails::Railtie.subclasses, Railigent::Railtie

    log_io = StringIO.new
    app_class = Class.new(Rails::Application) do
      config.eager_load = false
      config.secret_key_base = "test-secret-key-base-for-railigent-integration-test"
      config.logger = Logger.new(log_io)
      config.railigent.default_model = "llama3.2"
      config.railigent.max_iterations = 8
    end

    app = app_class.instance
    app.initialize!

    assert_equal "llama3.2", Railigent.configuration.default_model
    assert_equal 8, Railigent.configuration.max_iterations
    assert_equal Rails.logger, Railigent.logger

    # Verify provider resolves Rails credentials when ENV/config absent
    fake_creds = Struct.new(:data) do
      def dig(*keys)
        data.dig(*keys)
      end
    end.new({ railigent: { openai_api_key: "sk-from-rails-credentials-12345" } })

    app.define_singleton_method(:credentials) { fake_creds }
    provider = Railigent::Providers::OpenAI.new({})
    resolved_key = provider.send(
      :resolve_api_key,
      env_key: "NONEXISTENT_RAILIGENT_ENV_KEY",
      credential_paths: [%i[railigent openai_api_key]]
    )
    assert_equal "sk-from-rails-credentials-12345", resolved_key
  ensure
    Railigent::Instrumentation::LogSubscriber.detach!
    Rails.application = nil if Rails.respond_to?(:application=)
  end
end
