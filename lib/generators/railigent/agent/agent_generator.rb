# frozen_string_literal: true

require "rails/generators"

module Railigent
  module Generators
    # Generates a Railigent agent class and test file:
    #   bin/rails generate railigent:agent Support
    class AgentGenerator < ::Rails::Generators::NamedBase
      source_root File.expand_path("templates", __dir__)

      desc "Creates a Railigent agent in app/agents and a corresponding test in test/agents."

      class_option :model, type: :string, default: "llama3.2", desc: "Model name for the agent"
      class_option :provider, type: :string, default: nil, desc: "Optional provider override (ollama, openai, anthropic, gemini)"
      class_option :tools, type: :array, default: [], desc: "Tool names to register on the agent"

      def create_agent_file
        template "agent.rb.tt", File.join("app/agents", class_path, "#{normalized_file_name}_agent.rb")
      end

      def create_test_file
        template "agent_test.rb.tt", File.join("test/agents", class_path, "#{normalized_file_name}_agent_test.rb")
      end

      private

      def normalized_file_name
        file_name.sub(/_agent\z/, "")
      end

      def agent_class_name
        parts = class_path.map(&:camelize)
        parts << "#{normalized_file_name.camelize}Agent"
        parts.join("::")
      end
    end
  end
end
