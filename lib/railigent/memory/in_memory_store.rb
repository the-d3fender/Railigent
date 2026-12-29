# frozen_string_literal: true

module Railigent
  module Memory
    # Thread-safe in-memory persistence store requiring no database.
    class InMemoryStore < Store
      def initialize
        @mutex = Mutex.new
        @conversations = {}
        @runs = {}
        @idempotency_index = {}
        @tool_executions = Hash.new { |h, k| h[k] = [] }
      end

      def create_conversation(id:, agent_name: nil, metadata: {})
        @mutex.synchronize do
          @conversations[id] ||= {
            id: id,
            agent_name: agent_name,
            metadata: metadata.dup,
            messages: [],
            created_at: Time.now.utc
          }
        end
      end

      def find_conversation(id)
        @mutex.synchronize do
          data = @conversations[id]
          return nil unless data

          Conversation::Context.new(
            id: data[:id],
            messages: data[:messages].dup,
            metadata: data[:metadata].dup
          )
        end
      end

      def append_message(conversation_id:, message:)
        @mutex.synchronize do
          conv = @conversations[conversation_id] ||= {
            id: conversation_id,
            agent_name: nil,
            metadata: {},
            messages: [],
            created_at: Time.now.utc
          }
          conv[:messages] << message
          message
        end
      end

      def create_run(id:, conversation_id:, agent_name:, model:, provider:, status: :pending, idempotency_key: nil, metadata: {})
        @mutex.synchronize do
          record = {
            id: id,
            conversation_id: conversation_id,
            agent_name: agent_name,
            model: model,
            provider: provider,
            status: status.to_sym,
            idempotency_key: idempotency_key,
            iterations: 0,
            input_tokens: 0,
            output_tokens: 0,
            total_tokens: 0,
            estimated_cost: nil,
            duration: 0.0,
            output: nil,
            error_class: nil,
            error_message: nil,
            metadata: metadata.dup,
            started_at: Time.now.utc,
            finished_at: nil
          }
          @runs[id] = record
          @idempotency_index[idempotency_key] = id if idempotency_key
          record.dup
        end
      end

      def update_run(id, **attributes)
        @mutex.synchronize do
          record = @runs[id]
          return nil unless record

          attributes.each do |k, v|
            record[k.to_sym] = (k.to_sym == :status ? v.to_sym : v)
          end
          if attributes.key?(:input_tokens) || attributes.key?(:output_tokens)
            record[:total_tokens] = record[:input_tokens].to_i + record[:output_tokens].to_i
          end
          if %i[completed failed cancelled].include?(record[:status])
            record[:finished_at] ||= Time.now.utc
          end
          record.dup
        end
      end

      def find_run(id)
        @mutex.synchronize { @runs[id]&.dup }
      end

      def find_run_by_idempotency_key(idempotency_key)
        return nil if idempotency_key.nil? || idempotency_key.to_s.empty?

        @mutex.synchronize do
          run_id = @idempotency_index[idempotency_key]
          run_id ? @runs[run_id]&.dup : nil
        end
      end

      def record_tool_execution(run_id:, tool_call_id:, tool_name:, arguments: {}, output: nil, status: :completed, approved: nil, duration_ms: 0.0, error_message: nil)
        @mutex.synchronize do
          entry = {
            run_id: run_id,
            tool_call_id: tool_call_id,
            tool_name: tool_name.to_s,
            arguments: arguments,
            output: output,
            status: status.to_sym,
            approved: approved,
            duration_ms: duration_ms.to_f,
            error_message: error_message,
            created_at: Time.now.utc
          }
          @tool_executions[run_id] << entry
          entry.dup
        end
      end

      def tool_executions_for_run(run_id)
        @mutex.synchronize { @tool_executions[run_id].map(&:dup) }
      end
    end
  end
end
