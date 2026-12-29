# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "rails/generators/test_case"
require "generators/railigent/install/install_generator"
require "generators/railigent/agent/agent_generator"
require "generators/railigent/tool/tool_generator"

class InstallGeneratorTest < ::Rails::Generators::TestCase
  tests Railigent::Generators::InstallGenerator
  destination File.expand_path("../../tmp/generator_tests/install", __dir__)
  setup :prepare_destination

  def teardown
    FileUtils.rm_rf(destination_root)
    super
  end

  def test_install_generates_initializer_migration_and_examples
    run_generator

    assert_file "config/initializers/railigent.rb" do |content|
      assert_includes content, "Railigent.configure do |config|"
      assert_includes content, "config.default_provider = :ollama"
      assert_includes content, 'config.default_model = "llama3.2"'
      assert_includes content, "config.log_prompts = false"
    end

    assert_migration "db/migrate/create_railigent_tables.rb" do |content|
      assert_includes content, "create_table :railigent_conversations"
      assert_includes content, "create_table :railigent_messages"
      assert_includes content, "create_table :railigent_agent_runs"
      assert_includes content, "create_table :railigent_tool_executions"
    end

    assert_file "app/tools/echo_tool.rb" do |content|
      assert_includes content, "class EchoTool < Railigent::Tool::Base"
    end

    assert_file "app/agents/example_agent.rb" do |content|
      assert_includes content, "class ExampleAgent < Railigent::Agent"
    end
  end

  def test_install_with_skip_migrations_and_skip_examples
    run_generator ["--skip-migrations", "--skip-examples"]

    assert_file "config/initializers/railigent.rb" do |content|
      assert_includes content, "config.persistence = :none"
    end
    assert_no_migration "db/migrate/create_railigent_tables.rb"
    assert_no_file "app/agents/example_agent.rb"
    assert_no_file "app/tools/echo_tool.rb"
  end
end

class AgentGeneratorTest < ::Rails::Generators::TestCase
  tests Railigent::Generators::AgentGenerator
  destination File.expand_path("../../tmp/generator_tests/agent", __dir__)
  setup :prepare_destination

  def teardown
    FileUtils.rm_rf(destination_root)
    super
  end

  def test_generates_agent_and_test_without_duplicate_suffix
    run_generator ["Support", "--tools", "search_documents", "lookup_order"]

    assert_file "app/agents/support_agent.rb" do |content|
      assert_includes content, "class SupportAgent < Railigent::Agent"
      assert_includes content, "tool :search_documents"
      assert_includes content, "tool :lookup_order"
    end

    assert_file "test/agents/support_agent_test.rb" do |content|
      assert_includes content, "class SupportAgentTest < ActiveSupport::TestCase"
      assert_includes content, "Railigent::Providers::Mock"
    end
  end

  def test_handles_existing_agent_suffix_cleanly
    run_generator ["BillingAgent"]
    assert_file "app/agents/billing_agent.rb" do |content|
      assert_includes content, "class BillingAgent < Railigent::Agent"
    end
  end
end

class ToolGeneratorTest < ::Rails::Generators::TestCase
  tests Railigent::Generators::ToolGenerator
  destination File.expand_path("../../tmp/generator_tests/tool", __dir__)
  setup :prepare_destination

  def teardown
    FileUtils.rm_rf(destination_root)
    super
  end

  def test_generates_tool_and_test_with_security_options
    run_generator ["SearchDocuments", "--permission", "read_docs", "--requires-approval", "--timeout", "15"]

    assert_file "app/tools/search_documents_tool.rb" do |content|
      assert_includes content, "class SearchDocumentsTool < Railigent::Tool::Base"
      assert_includes content, "tool_name :search_documents"
      assert_includes content, "permission :read_docs"
      assert_includes content, "requires_approval true"
      assert_includes content, "timeout 15"
    end

    assert_file "test/tools/search_documents_tool_test.rb" do |content|
      assert_includes content, "class SearchDocumentsToolTest < ActiveSupport::TestCase"
    end
  end
end
