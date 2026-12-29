# frozen_string_literal: true

module Railigent
  module Execution
    # Structured result returned from running a Railigent::Agent.
    class Response
      attr_reader :content,
                  :status,
                  :messages,
                  :tool_results,
                  :audit_events,
                  :usage,
                  :iterations,
                  :duration,
                  :model,
                  :provider,
                  :run_id,
                  :conversation_id,
                  :error,
                  :metadata

      def initialize(
        content: "",
        status: :completed,
        messages: [],
        tool_results: [],
        audit_events: [],
        usage: nil,
        iterations: 0,
        duration: 0.0,
        model: nil,
        provider: nil,
        run_id: nil,
        conversation_id: nil,
        error: nil,
        metadata: {}
      )
        @content = content.to_s
        @status = status.to_sym
        @messages = Array(messages)
        @tool_results = Array(tool_results)
        @audit_events = Array(audit_events)
        @usage = usage || Usage.new
        @iterations = iterations
        @duration = duration.to_f
        @model = model
        @provider = provider
        @run_id = run_id
        @conversation_id = conversation_id
        @error = error
        @metadata = metadata.is_a?(Hash) ? metadata.dup : {}
      end

      def success?
        status == :completed
      end

      def failed?
        status == :failed
      end

      def cancelled?
        status == :cancelled
      end

      def to_s
        content
      end

      def to_h
        {
          content: content,
          status: status,
          iterations: iterations,
          duration: duration,
          model: model,
          provider: provider,
          run_id: run_id,
          conversation_id: conversation_id,
          usage: usage.to_h,
          tool_results: tool_results.map(&:to_h),
          error: error ? { class: error.class.name, message: error.message } : nil,
          metadata: metadata
        }
      end
    end
  end
end
