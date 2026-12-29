# frozen_string_literal: true

require "zeitwerk"
require_relative "railigent/version"
require_relative "railigent/errors"

module Railigent
  class << self
    def loader
      @loader ||= begin
        loader = Zeitwerk::Loader.for_gem
        loader.inflector.inflect(
          "openai" => "OpenAI",
          "http_client" => "HTTPClient",
          "sse_formatter" => "SSEFormatter"
        )
        loader.ignore("#{__dir__}/railigent/version.rb")
        loader.ignore("#{__dir__}/railigent/errors.rb")
        loader.ignore("#{__dir__}/railigent/railtie.rb")
        loader.ignore("#{__dir__}/railigent/memory/records.rb")
        loader.ignore("#{__dir__}/generators")
        loader.setup
        loader
      end
    end

    def configuration
      @configuration ||= Configuration.new
    end

    def configure
      yield(configuration) if block_given?
      configuration.validate!
      configuration
    end

    def reset_configuration!
      @configuration = Configuration.new
    end

    def logger
      configuration.logger || (defined?(Rails) && Rails.respond_to?(:logger) ? Rails.logger : nil)
    end
  end
end

Railigent.loader

require_relative "railigent/railtie" if defined?(Rails::Railtie)
