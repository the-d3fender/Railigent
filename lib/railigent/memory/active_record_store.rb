# frozen_string_literal: true

module Railigent
  module Memory
    # Active Record persistence adapter for conversations, messages, agent runs,
    # tool executions, execution status, and usage metrics.
    class ActiveRecordStore < Store
      def initialize
        ensure_active_record!
      end

      def create_conversation(id:, agent_name: nil, metadata: {})
        Records::Conversation.find_or_create_by!(id: id) do |conv|
          conv.agent_name = agent_name
          conv.metadata = metadata || {}
        end
      end

      def find_conversation(id)
        record = Records::Conversation.includes(:messages).find_by(id: id)
        return nil unless record

        msgs = record.messages.order(:id).map do |m|
          Conversation::Message.new(
            role: m.role.to_sym,
            content: m.content.to_s,
            tool_calls: symbolize_tool_calls(m.tool_calls),
            tool_call_id: m.tool_call_id,
            name: m.name,
            metadata: m.metadata || {},
            created_at: m.created_at || Time.now.utc
          )
        end

        Conversation::Context.new(
          id: record.id,
          messages: msgs,
          metadata: record.metadata || {}
        )
      end

      def append_message(conversation_id:, message:)
        Records::Conversation.find_or_create_by!(id: conversation_id)
        Records::Message.create!(
          conversation_id: conversation_id,
          role: message.role.to_s,
          content: message.content,
          tool_calls: message.tool_calls,
          tool_call_id: message.tool_call_id,
          name: message.name,
          metadata: message.metadata
        )
      end

      def create_run(id:, conversation_id:, agent_name:, model:, provider:, status: :pending, idempotency_key: nil, metadata: {})
        Records::Conversation.find_or_create_by!(id: conversation_id) do |conv|
          conv.agent_name = agent_name
        end

        record = Records::AgentRun.create!(
          id: id,
          conversation_id: conversation_id,
          agent_name: agent_name.to_s,
          model: model,
          provider: provider.to_s,
          status: status.to_s,
          idempotency_key: idempotency_key,
          metadata: metadata || {},
          started_at: Time.now.utc
        )
        run_to_hash(record)
      end

      def update_run(id, **attributes)
        record = Records::AgentRun.find_by(id: id)
        return nil unless record

        updates = {}
        allowed = %i[
          status iterations input_tokens output_tokens total_tokens
          estimated_cost duration output error_class error_message metadata finished_at
        ]
        attributes.each do |k, v|
          key = k.to_sym
          next unless allowed.include?(key)

          updates[key] = (key == :status ? v.to_s : v)
        end

        if updates.key?(:input_tokens) || updates.key?(:output_tokens)
          in_tok = updates.fetch(:input_tokens, record.input_tokens).to_i
          out_tok = updates.fetch(:output_tokens, record.output_tokens).to_i
          updates[:total_tokens] = in_tok + out_tok
        end

        if %w[completed failed cancelled].include?(updates[:status])
          updates[:finished_at] ||= Time.now.utc
        end

        record.update!(updates)
        run_to_hash(record)
      end

      def find_run(id)
        record = Records::AgentRun.find_by(id: id)
        record ? run_to_hash(record) : nil
      end

      def find_run_by_idempotency_key(idempotency_key)
        return nil if idempotency_key.nil? || idempotency_key.to_s.empty?

        record = Records::AgentRun.find_by(idempotency_key: idempotency_key)
        record ? run_to_hash(record) : nil
      end

      def record_tool_execution(run_id:, tool_call_id:, tool_name:, arguments: {}, output: nil, status: :completed, approved: nil, duration_ms: 0.0, error_message: nil)
        record = Records::ToolExecution.create!(
          agent_run_id: run_id,
          tool_call_id: tool_call_id,
          tool_name: tool_name.to_s,
          arguments: arguments || {},
          output: output,
          status: status.to_s,
          approved: approved,
          duration_ms: duration_ms.to_f,
          error_message: error_message
        )
        tool_execution_to_hash(record)
      end

      def tool_executions_for_run(run_id)
        Records::ToolExecution.where(agent_run_id: run_id).order(:id).map do |rec|
          tool_execution_to_hash(rec)
        end
      end

      private

      def ensure_active_record!
        unless defined?(::ActiveRecord::Base)
          raise PersistenceError,
                "Active Record is not loaded. Add activerecord to your Gemfile or use stateless/in_memory persistence."
        end

        require_relative "records" unless defined?(Railigent::Memory::Records::AgentRun)
      end

      def symbolize_tool_calls(raw_calls)
        Array(raw_calls).map do |tc|
          next tc unless tc.is_a?(Hash)

          {
            id: tc["id"] || tc[:id],
            name: tc["name"] || tc[:name],
            arguments: tc["arguments"] || tc[:arguments] || {}
          }
        end
      end

      def run_to_hash(record)
        {
          id: record.id,
          conversation_id: record.conversation_id,
          agent_name: record.agent_name,
          provider: record.provider,
          model: record.model,
          status: record.status.to_sym,
          idempotency_key: record.idempotency_key,
          iterations: record.iterations,
          input_tokens: record.input_tokens,
          output_tokens: record.output_tokens,
          total_tokens: record.total_tokens,
          estimated_cost: record.estimated_cost&.to_f,
          duration: record.duration,
          output: record.output,
          error_class: record.error_class,
          error_message: record.error_message,
          metadata: record.metadata,
          started_at: record.started_at,
          finished_at: record.finished_at
        }
      end

      def tool_execution_to_hash(record)
        {
          id: record.id,
          run_id: record.agent_run_id,
          tool_call_id: record.tool_call_id,
          tool_name: record.tool_name,
          arguments: record.arguments,
          output: record.output,
          status: record.status.to_sym,
          approved: record.approved,
          duration_ms: record.duration_ms,
          error_message: record.error_message,
          created_at: record.created_at
        }
      end
    end
  end
end
