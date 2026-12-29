# frozen_string_literal: true

module Railigent
  module Tool
    # Immutable audit record for every tool invocation attempt (succeeded, failed, denied, or blocked).
    class AuditEvent
      attr_reader :tool_name, :tool_call_id, :arguments, :actor, :status, :approved, :duration, :error, :timestamp

      def initialize(
        tool_name:,
        tool_call_id: nil,
        arguments: {},
        actor: nil,
        status: :completed,
        approved: nil,
        duration: 0.0,
        error: nil,
        timestamp: Time.now.utc
      )
        @tool_name = tool_name.to_s
        @tool_call_id = tool_call_id
        @arguments = Instrumentation::Sanitizer.sanitize_hash(arguments.is_a?(Hash) ? arguments : {})
        @actor = actor
        @status = status.to_sym
        @approved = approved
        @duration = duration.to_f
        @error = error ? Instrumentation::Sanitizer.sanitize_string(error.to_s) : nil
        @timestamp = timestamp
        freeze
      end

      def to_h
        {
          tool_name: tool_name,
          tool_call_id: tool_call_id,
          arguments: arguments,
          actor: actor_identifier,
          status: status,
          approved: approved,
          duration: duration,
          error: error,
          timestamp: timestamp
        }
      end

      private

      def actor_identifier
        return nil if actor.nil?
        return actor.id if actor.respond_to?(:id)

        actor.to_s
      end
    end
  end
end
