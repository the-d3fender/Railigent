# frozen_string_literal: true

require "rails/generators"

module Railigent
  module Generators
    # Generates a Railigent tool class and test file:
    #   bin/rails generate railigent:tool SearchDocuments
    class ToolGenerator < ::Rails::Generators::NamedBase
      source_root File.expand_path("templates", __dir__)

      desc "Creates a Railigent tool in app/tools and a corresponding test in test/tools."

      class_option :description, type: :string, default: nil, desc: "Tool description exposed to the model"
      class_option :timeout, type: :numeric, default: 15, desc: "Execution timeout in seconds"
      class_option :permission, type: :string, default: nil, desc: "Optional required permission symbol"
      class_option :requires_approval, type: :boolean, default: false, desc: "Require human approval before execution"

      def create_tool_file
        template "tool.rb.tt", File.join("app/tools", class_path, "#{normalized_file_name}_tool.rb")
      end

      def create_test_file
        template "tool_test.rb.tt", File.join("test/tools", class_path, "#{normalized_file_name}_tool_test.rb")
      end

      private

      def normalized_file_name
        file_name.sub(/_tool\z/, "")
      end

      def tool_class_name
        parts = class_path.map(&:camelize)
        parts << "#{normalized_file_name.camelize}Tool"
        parts.join("::")
      end

      def tool_description
        options[:description] || "Execute #{normalized_file_name.tr('_', ' ')}."
      end
    end
  end
end
