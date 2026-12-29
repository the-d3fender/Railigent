# frozen_string_literal: true

module Railigent
  module Memory
    # Abstract persistence store interface.
    class Store
      def create_conversation(id:, agent_name: nil, metadata: {})
        raise NotImplementedError
      end

      def find_conversation(id)
        raise NotImplementedError
      end

      def append_message(conversation_id:, message:)
        raise NotImplementedError
      end

      def create_run(id:, conversation_id:, agent_name:, model:, provider:, status: :pending, idempotency_key: nil, metadata: {})
        raise NotImplementedError
      end

      def update_run(id, **attributes)
        raise NotImplementedError
      end

      def find_run(id)
        raise NotImplementedError
      end

      def find_run_by_idempotency_key(idempotency_key)
        raise NotImplementedError
      end

      def record_tool_execution(run_id:, tool_call_id:, tool_name:, arguments: {}, output: nil, status: :completed, approved: nil, duration_ms: 0.0, error_message: nil)
        raise NotImplementedError
      end

      def tool_executions_for_run(run_id)
        raise NotImplementedError
      end
    end
  end
end
