# frozen_string_literal: true

require "rails/generators"
require "rails/generators/migration"

module Railigent
  module Generators
    class InstallGenerator < ::Rails::Generators::Base
      include ::Rails::Generators::Migration

      source_root File.expand_path("templates", __dir__)

      desc "Installs Railigent configuration, optional Active Record migrations, and example agent/tool."

      class_option :provider, type: :string, default: "ollama", desc: "Default AI provider (ollama, openai, anthropic, gemini)"
      class_option :model, type: :string, default: "llama3.2", desc: "Default model name"
      class_option :skip_migrations, type: :boolean, default: false, desc: "Skip generating Active Record persistence migrations"
      class_option :skip_examples, type: :boolean, default: false, desc: "Skip generating example agent and tool"

      def self.next_migration_number(dirname)
        next_num = current_migration_number(dirname) + 1
        [Time.now.utc.strftime("%Y%m%d%H%M%S"), format("%.14d", next_num)].max
      end

      def create_initializer
        template "initializer.rb.tt", "config/initializers/railigent.rb"
      end

      def generate_migration
        return if options[:skip_migrations]

        migration_template "create_railigent_tables.rb.tt", "db/migrate/create_railigent_tables.rb"
      end

      def create_examples
        return if options[:skip_examples]

        template "echo_tool.rb.tt", "app/tools/echo_tool.rb"
        template "example_agent.rb.tt", "app/agents/example_agent.rb"
      end

      def show_post_install_message
        say ""
        say "Railigent has been installed!", :green
        say "Next steps:"
        say "  1. Review config/initializers/railigent.rb"
        say "  2. Run `bin/rails db:migrate` (if using Active Record persistence)" unless options[:skip_migrations]
        say "  3. Start Ollama locally (`ollama serve` & `ollama pull #{options[:model]}`)" if options[:provider] == "ollama"
        say "  4. Try your agent in `bin/rails console`: ExampleAgent.run(\"Hello!\")" unless options[:skip_examples]
        say ""
      end

      private

      def migration_version
        if defined?(::ActiveRecord::Migration) && ::ActiveRecord::Migration.respond_to?(:current_version)
          "[#{::ActiveRecord::Migration.current_version}]"
        else
          "[8.1]"
        end
      end
    end
  end
end
