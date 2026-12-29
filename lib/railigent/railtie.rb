# frozen_string_literal: true

require "rails/railtie"

module Railigent
  # Integrates Railigent with Ruby on Rails:
  # - Autoloads app/agents, app/tools, and app/workflows
  # - Applies config.railigent settings and Rails.logger
  # - Attaches the safe LogSubscriber (never logs API keys or prompts by default)
  # - Registers Rails generators
  class Railtie < ::Rails::Railtie
    config.railigent = ActiveSupport::OrderedOptions.new

    initializer "railigent.autoload_paths", before: :set_autoload_paths do |app|
      %w[app/agents app/tools app/workflows].each do |relative_path|
        full_path = app.root.join(relative_path)
        app.config.autoload_paths << full_path.to_s if full_path.exist? && !app.config.autoload_paths.include?(full_path.to_s)
      end
    end

    initializer "railigent.configure" do |app|
      Railigent.configuration.logger ||= Rails.logger

      app.config.railigent.each do |key, value|
        setter = :"#{key}="
        Railigent.configuration.public_send(setter, value) if Railigent.configuration.respond_to?(setter)
      end

      unless app.config.railigent.attach_log_subscriber == false
        Railigent::Instrumentation::LogSubscriber.attach!
      end
    end
  end
end
