# frozen_string_literal: true

module Railigent
  module Memory
    # Shared Active Record schema definition used by migrations and test suites.
    module Schema
      module_function

      def create_tables(migration)
        migration.create_table :railigent_conversations, id: :string do |t|
          t.string :agent_name
          t.json :metadata, default: {}
          t.timestamps
        end
        migration.add_index :railigent_conversations, :agent_name

        migration.create_table :railigent_messages do |t|
          t.string :conversation_id, null: false
          t.string :role, null: false
          t.text :content
          t.json :tool_calls, default: []
          t.string :tool_call_id
          t.string :name
          t.json :metadata, default: {}
          t.timestamps
        end
        migration.add_index :railigent_messages, :conversation_id
        migration.add_foreign_key :railigent_messages, :railigent_conversations, column: :conversation_id

        migration.create_table :railigent_agent_runs, id: :string do |t|
          t.string :conversation_id, null: false
          t.string :agent_name, null: false
          t.string :provider
          t.string :model
          t.string :status, null: false, default: "pending"
          t.string :idempotency_key
          t.integer :iterations, null: false, default: 0
          t.integer :input_tokens, null: false, default: 0
          t.integer :output_tokens, null: false, default: 0
          t.integer :total_tokens, null: false, default: 0
          t.decimal :estimated_cost, precision: 12, scale: 6
          t.float :duration, default: 0.0
          t.text :output
          t.string :error_class
          t.text :error_message
          t.json :metadata, default: {}
          t.datetime :started_at
          t.datetime :finished_at
          t.timestamps
        end
        migration.add_index :railigent_agent_runs, :conversation_id
        migration.add_index :railigent_agent_runs, :status
        migration.add_index :railigent_agent_runs, :idempotency_key, unique: true
        migration.add_foreign_key :railigent_agent_runs, :railigent_conversations, column: :conversation_id

        migration.create_table :railigent_tool_executions do |t|
          t.string :agent_run_id, null: false
          t.string :tool_call_id
          t.string :tool_name, null: false
          t.json :arguments, default: {}
          t.json :output
          t.string :status, null: false, default: "completed"
          t.boolean :approved
          t.float :duration_ms, default: 0.0
          t.text :error_message
          t.timestamps
        end
        migration.add_index :railigent_tool_executions, :agent_run_id
        migration.add_index :railigent_tool_executions, :tool_name
        migration.add_foreign_key :railigent_tool_executions, :railigent_agent_runs, column: :agent_run_id
      end
    end
  end
end
