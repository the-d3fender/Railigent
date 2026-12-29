# frozen_string_literal: true

require "test_helper"
require "active_record"

class MemoryPersistenceTest < Minitest::Test
  class LookupTool < Railigent::Tool::Base
    tool_name :lookup_account
    description "Look up account"
    param :account_id, type: :string, required: true

    def call(account_id:)
      { account_id: account_id, plan: "pro" }
    end
  end

  class PersistentAgent < Railigent::Agent
    provider :mock
    model "llama3.2"
    instructions "You are a persistent assistant."
    tool LookupTool
  end

  def setup
    super
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    ActiveRecord::Migration.verbose = false
    ActiveRecord::Schema.define do
      Railigent::Memory::Schema.create_tables(self)
    end
    Railigent::Memory.reset_in_memory_store!
  end

  def test_stateless_execution_creates_no_database_records
    Railigent.configure { |c| c.persistence = :none }
    Railigent::Providers::Mock.enqueue("Stateless reply")

    response = PersistentAgent.run("Hello stateless")
    assert response.success?
    assert_equal "Stateless reply", response.content

    store = Railigent::Memory::ActiveRecordStore.new
    assert_nil store.find_conversation(response.conversation_id)
    assert_nil store.find_run(response.run_id)
  end

  def test_in_memory_persistence_tracks_conversation_runs_and_tools
    Railigent.configure { |c| c.persistence = :in_memory }
    Railigent::Providers::Mock.enqueue(
      { content: "", tool_calls: [{ id: "tc_1", name: "lookup_account", arguments: { "account_id" => "acct_1" } }] },
      { content: "Account acct_1 is on pro.", usage: { input_tokens: 30, output_tokens: 12 } }
    )

    response = PersistentAgent.run("Check acct_1", idempotency_key: "key-inmem-1")
    store = Railigent::Memory.resolve(:in_memory)

    conv = store.find_conversation(response.conversation_id)
    assert_equal 4, conv.size
    run = store.find_run_by_idempotency_key("key-inmem-1")
    assert_equal :completed, run[:status]
    assert_equal 2, run[:iterations]
    assert_equal 1, store.tool_executions_for_run(response.run_id).size
  end

  def test_active_record_persistence_saves_and_reloads_multi_turn_conversation
    Railigent.configure do |c|
      c.persistence = :active_record
      c.cost_per_million_tokens["llama3.2"] = { input: 1.0, output: 2.0 }
    end

    Railigent::Providers::Mock.enqueue(
      { content: "", tool_calls: [{ id: "tc_ar_1", name: "lookup_account", arguments: { "account_id" => "acct_42" } }], usage: { input_tokens: 100, output_tokens: 20 } },
      { content: "Account acct_42 is active on Pro.", usage: { input_tokens: 120, output_tokens: 30 } },
      { content: "Yes, still Pro!", usage: { input_tokens: 150, output_tokens: 10 } }
    )

    r1 = PersistentAgent.run("Look up acct_42", idempotency_key: "ar-run-1")
    assert r1.success?

    # Resume same conversation by ID from database
    r2 = PersistentAgent.run("Confirm plan", conversation: r1.conversation_id, idempotency_key: "ar-run-2")
    assert r2.success?
    assert_equal r1.conversation_id, r2.conversation_id
    assert_equal "Yes, still Pro!", r2.content

    store = Railigent::Memory::ActiveRecordStore.new
    reloaded = store.find_conversation(r1.conversation_id)
    assert_equal 6, reloaded.size

    run1 = store.find_run(r1.run_id)
    assert_equal :completed, run1[:status]
    assert_equal 220, run1[:input_tokens]
    assert_equal 50, run1[:output_tokens]
    assert_equal 270, run1[:total_tokens]
    assert_in_delta 0.00032, run1[:estimated_cost], 0.000001

    tool_execs = store.tool_executions_for_run(r1.run_id)
    assert_equal 1, tool_execs.size
    assert_equal "lookup_account", tool_execs.first[:tool_name]
    assert_equal :completed, tool_execs.first[:status]
    assert_equal({ "account_id" => "acct_42", "plan" => "pro" }, tool_execs.first[:output])
  end

  def test_active_record_persists_failed_run_status
    Railigent.configure { |c| c.persistence = :active_record }
    Railigent::Providers::Mock.enqueue(Railigent::NetworkError.new("Timeout talking to sk-secretkey1234567890", provider: :mock))

    response = PersistentAgent.run("Trigger failure", raise_on_error: false)
    assert response.failed?

    store = Railigent::Memory::ActiveRecordStore.new
    run = store.find_run(response.run_id)
    assert_equal :failed, run[:status]
    assert_equal "Railigent::NetworkError", run[:error_class]
    refute_includes run[:error_message], "sk-secretkey1234567890"
    assert_includes run[:error_message], "[FILTERED]"
  end
end
